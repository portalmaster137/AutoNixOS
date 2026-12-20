read_passphrases() {
  local name first again
  local -a prompts=(shared)
  if [[ $keys == separate ]]; then prompts=("${names[@]}"); fi
  for name in "${prompts[@]}"; do
    while true; do
      first=$(ui "Disk encryption" --insecure --passwordbox "Choose a LUKS2 passphrase ($name). You need it at boot." 0 65)
      again=$(ui "Disk encryption" --insecure --passwordbox "Confirm the passphrase ($name)." 0 65)
      if [[ -n $first && $first == "$again" ]]; then break; fi
      notice "Enter the same nonempty passphrase twice."
    done
    secrets[$name]=$first
  done
}

unlock() {
  local key=$2
  if [[ $keys == shared ]]; then key=shared; fi
  printf '%s' "${secrets[$key]}" | cryptsetup luksFormat --type luks2 --batch-mode --key-file=- "$1"
  printf '%s' "${secrets[$key]}" | cryptsetup open --key-file=- "$1" "$2"
  wipefs -a "/dev/mapper/$2"
}

mount_checked() {
  local expected actual
  mount --mkdir "$1" "$2"
  expected=$(lsblk -dnro MAJ:MIN "$1")
  actual=$(findmnt -rn -M "$2" -o MAJ:MIN)
  [[ -n $expected && $actual == "$expected" ]] || die "Wrong device mounted at $2"
}

prepare_storage() {
  part() { if [[ $1 == *[0-9] ]]; then echo "${1}p$2"; else echo "$1$2"; fi; }
  echo "[1/5] Checking targets and creating GPT partitions"
  members=()
  for i in "${!disks[@]}"; do
    d=${disks[i]}
    check_disk "$d"
    [[ $(identity "$d") == "${ids[i]}" ]] || die "Disk changed"
  done
  for i in "${!disks[@]}"; do
    d=${disks[i]}
    check_disk "$d"
    [[ $(identity "$d") == "${ids[i]}" ]] || die "Disk changed"
    wipefs -a "$d"
    if (( i == 0 )); then sgdisk -o -n "1:0:+${esp}M" -t 1:ef00 -n 2:0:0 -t 2:8309 "$d"
    elif (( i < systems )); then sgdisk -o -n 1:0:0 -t 1:8309 "$d"
    else sgdisk -o -n 1:0:0 -t 1:fd00 "$d"; members+=("$(part "$d" 1)")
    fi
    partprobe "$d"
    udevadm settle
  done
  efi=$(part "${disks[0]}" 1)
  a=$(part "${disks[0]}" 2)
  parts=("$efi" "$a")
  if (( systems == 2 )); then b=$(part "${disks[1]}" 1); parts+=("$b"); fi
  md=/dev/md127
  for p in "${parts[@]}" "${members[@]}"; do wipefs -a "$p"; done
  echo "[2/5] Creating EFI filesystem and encrypted volumes"
  mkfs.fat -F32 "$efi"
  if (( count )); then mdadm --create "$md" --metadata=1.2 --level="$level" --raid-devices="$count" --run "${members[@]}"; fi
  unlock "$a" fast0
  pvs_list=(/dev/mapper/fast0)
  filesystems=(/dev/vg0/root /dev/vg0/home)
  if (( systems == 2 )); then
    unlock "$b" fast1
    pvs_list+=(/dev/mapper/fast1)
    b=$(cryptsetup luksUUID "$b")
  fi
  if (( count )); then
    unlock "$md" storage
    filesystems+=(/dev/mapper/storage)
    data=$(cryptsetup luksUUID "$md")
  fi
  unset secrets
  echo "[3/5] Allocating logical volumes and formatting filesystems"
  pvcreate "${pvs_list[@]}"
  vgcreate vg0 "${pvs_list[@]}"
  lvcreate -L "${root}G" -n root vg0
  if (( swap )); then lvcreate -L "${swap}G" -n swap vg0; mkswap /dev/vg0/swap; fi
  if (( home )); then lvcreate -L "${home}G" -n home vg0; else lvcreate -l 100%FREE -n home vg0; fi
  for dev in "${filesystems[@]}"; do "mkfs.$fs" "$dev"; done
  echo "[4/5] Mounting and checking filesystems"
  mount_checked /dev/vg0/root /mnt
  mount_checked "$efi" /mnt/boot
  mount_checked /dev/vg0/home /mnt/home
  if (( count )); then mount_checked /dev/mapper/storage "/mnt$mountpoint"; else mountpoint="/home/$user"; fi
  a=$(cryptsetup luksUUID "$a")
  efi_id=$(blkid -s UUID -o value "$efi")
  [[ -n $efi_id && -n $a ]] || die "Missing filesystem IDs"
  settings "$a" "$b" "$data" "$efi_id"
}
