die() { echo "$*" >&2; exit 1; }
check_disk() {
  local d=$1 info node types mounts nodes
  info=$(lsblk -dnro TYPE,RO,RM,TRAN "$d") || die "Cannot read $d"
  [[ $info =~ ^disk[[:space:]]+0[[:space:]]+0[[:space:]]+(nvme|sata|ata|sas)$ ]] || die "Unsupported disk: $d"
  types=$(lsblk -nrpo TYPE "$d") || die "Cannot inspect $d"
  [[ $types =~ ^disk([[:space:]]+part)*$ ]] || die "Active stack on $d"
  mounts=$(lsblk -nrpo MOUNTPOINTS "$d") || die "Cannot check mounts"
  [[ -z ${mounts//[[:space:]]/} ]] || die "Mounted or swap on $d"
  nodes=$(lsblk -nrpo NAME "$d") || die "Cannot check holders"
  for node in $nodes; do
    if compgen -G "/sys/class/block/${node##*/}/holders/*" >/dev/null; then die "$node busy"; fi
  done
}
mode=preview
case ${1:-} in
  --list) lsblk -o NAME,SIZE,MODEL,SERIAL,TRAN,ROTA,FSTYPE,MOUNTPOINTS; exit 0 ;;
  --install|'') ;;
  *) die "Usage: install-five [--list|--install] (default: plan only)" ;;
esac
if [[ ${1:-} == --install ]]; then mode=installation; fi
wizard
summary
[[ ${1:-} == --install ]] || exit 0
[[ $EUID == 0 && -d /sys/firmware/efi/efivars && -e /etc/NIXOS ]] || die "Use a UEFI NixOS live system as root"
for cmd in nixos-install nixos-enter nixos-generate-config nix; do command -v "$cmd"; done
mkdir -p /mnt
if mountpoint -q /mnt || vgs vg0 >/dev/null 2>&1; then die "Target mount or VG already exists"; fi
[[ -z $(ls -A /mnt) && ! -e /dev/vg0 && ! -e /dev/md127 ]] || die "Need empty /mnt and free vg0 and md127"
for name in fast0 fast1 storage; do [[ ! -e /dev/mapper/$name ]] || die "$name taken"; done
tmp=$(mktemp -d)
cp "$TEMPLATE"/{flake.nix,flake.lock,install.sh,wizard.sh,system.nix} "$tmp/"
nixos-generate-config --show-hardware-config --no-filesystems > "$tmp/hardware-configuration.nix"
settings() {
  jq -n --arg host "$host" --arg user "$user" --arg zone "$zone" --arg locale "$locale" \
    --arg keymap "$keymap" --argjson ssh "$ssh" --arg fs "$fs" --arg mount "$mountpoint" \
    --argjson size "$swap" --arg a "$1" --arg b "$2" --arg data "$3" --arg esp "$4" \
    '{$host,$user,$zone,$locale,$keymap,$ssh,$fs,$mount,$a,$b,$data,$esp,swap:($size>0)}' > "$tmp/settings.json"
}
b="" data=""
if (( systems == 2 )); then b=b; fi
if (( count )); then data=data; fi
settings a "$b" "$data" esp
export NIX_CONFIG="experimental-features = nix-command flakes"
nix eval --raw "path:$tmp#nixosConfigurations.base.config.system.build.toplevel.drvPath"
echo
confirm=$(ui "Permanent data loss" --inputbox "All partitions on the selected disks will be destroyed. Type exactly:\nERASE ${disks[*]}" 0 74)
[[ $confirm == "ERASE ${disks[*]}" ]] || die Cancelled
part() { if [[ $1 == *[0-9] ]]; then echo "${1}p$2"; else echo "$1$2"; fi; }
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
  udevadm settle
done
efi=$(part "${disks[0]}" 1)
a=$(part "${disks[0]}" 2)
parts=("$efi" "$a")
if (( systems == 2 )); then b=$(part "${disks[1]}" 1); parts+=("$b"); fi
md=/dev/md127
for p in "${parts[@]}" "${members[@]}"; do wipefs -a "$p"; done
mkfs.fat -F32 "$efi"
if (( count )); then mdadm --create "$md" --metadata=1.2 --level="$level" --raid-devices="$count" --run "${members[@]}"; fi
unlock() {
  echo "Set and unlock LUKS2 password for $2"
  cryptsetup luksFormat --type luks2 --batch-mode --verify-passphrase "$1"
  cryptsetup open "$1" "$2"
  wipefs -a "/dev/mapper/$2"
}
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
pvcreate "${pvs_list[@]}"
vgcreate vg0 "${pvs_list[@]}"
lvcreate -L "${root}G" -n root vg0
if (( swap )); then lvcreate -L "${swap}G" -n swap vg0; mkswap /dev/vg0/swap; fi
if (( home )); then lvcreate -L "${home}G" -n home vg0; else lvcreate -l 100%FREE -n home vg0; fi
for dev in "${filesystems[@]}"; do "mkfs.$fs" "$dev"; done
mount /dev/vg0/root /mnt
mount --mkdir "$efi" /mnt/boot
mount --mkdir /dev/vg0/home /mnt/home
if (( count )); then mount --mkdir /dev/mapper/storage "/mnt$mountpoint"; else mountpoint="/home/$user"; fi
settings "$(cryptsetup luksUUID "$a")" "$b" "$data" "$(blkid -s UUID -o value "$efi")"
mkdir -p /mnt/etc
cp -r "$tmp" /mnt/etc/nixos
chmod -R u+w /mnt/etc/nixos
nixos-install --flake path:/mnt/etc/nixos#base --no-root-passwd
nixos-enter --root /mnt -c "chown $user:users /home/$user '$mountpoint' && passwd $user"
sync
echo "Installed. Reboot when ready. If using RAID, check /proc/mdstat first."
