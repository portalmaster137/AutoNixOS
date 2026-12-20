host="" user="" zone="" locale="" keymap="" ssh="" level="" fs="" esp="" root="" swap="" home="" mountpoint=""
die() { echo "$*" >&2; exit 1; }
ask() {
  local answer
  read -r -p "$2 [$3] " answer
  printf -v "$1" '%s' "${answer:-$3}"
}
check_disk() {
  local d=$1 info node
  info=$(lsblk -dnro TYPE,RO,RM,ROTA,TRAN "$d")
  [[ $info =~ ^disk[[:space:]]+0[[:space:]]+0[[:space:]]+0[[:space:]]+(nvme|sata|ata|sas)$ ]] ||
    die "Expected a fixed writable non-rotational disk: $d"
  [[ $(lsblk -nrpo TYPE "$d" | grep -vcE '^(disk|part)$' || true) == 0 ]] ||
    die "Active device stack on $d"
  [[ -z $(lsblk -nrpo MOUNTPOINTS "$d" | tr -d '[:space:]') ]] || die "Mounted or swap on $d"
  for node in $(lsblk -nrpo NAME "$d"); do
    if compgen -G "/sys/class/block/${node##*/}/holders/*" >/dev/null; then die "$node busy"; fi
  done
}
case ${1:-} in
  --list) lsblk -o NAME,SIZE,MODEL,SERIAL,TRAN,ROTA,FSTYPE,MOUNTPOINTS; exit 0 ;;
  --install|'') ;;
  *) die "Usage: install-five [--list|--install] (default: plan only)" ;;
esac
lsblk -o NAME,SIZE,MODEL,SERIAL,TRAN,ROTA,FSTYPE,MOUNTPOINTS
disks=()
ids=()
for role in 'NVMe with EFI' 'Second NVMe' 'SSD 1' 'SSD 2' 'SSD 3'; do
  read -r -p "$role (whole /dev/... path): " path
  d=$(realpath -e "$path")
  check_disk "$d"
  if (( ${#disks[@]} < 2 )); then
    [[ $d =~ ^/dev/nvme[0-9]+n[0-9]+$ ]] || die "NVMe required"
  fi
  for other in "${disks[@]}"; do [[ $other != "$d" ]] || die "Duplicate disk"; done
  disks+=("$d")
  ids+=("$(lsblk -dnro MAJ:MIN,SIZE,SERIAL,WWN "$d")-$(cat "/sys/class/block/${d##*/}/diskseq")")
done
ask host Hostname nixos
ask user 'Administrator login' owner
ask zone 'Time zone' UTC
ask locale Locale en_US.UTF-8
ask keymap 'Console keymap' us
ask ssh 'Enable SSH (true/false)' false
ask level 'RAID level (5 parity, 1 triple mirror, 0 stripe without redundancy)' 5
ask fs 'Filesystem (ext4/xfs)' ext4
ask esp 'EFI size MiB' 1024
ask root 'Root GiB' 128
ask swap 'Swap GiB (0 disables)' 64
ask home 'Home GiB (0 uses remaining space)' 0
ask mountpoint 'Storage mount' "/home/$user/Storage"
[[ $host =~ ^[a-zA-Z][a-zA-Z0-9-]{0,61}[a-zA-Z0-9]$ && $user =~ ^[a-z_][a-z0-9_-]{0,30}$ ]] || die "Invalid hostname or login"
if getent passwd "$user" >/dev/null; then die "Choose an unused login"; fi
[[ $level =~ ^[015]$ && $fs =~ ^(ext4|xfs)$ && $ssh =~ ^(true|false)$ ]] || die "Invalid option"
[[ $mountpoint == "/home/$user/Storage" || $mountpoint =~ ^/(srv|mnt)/[a-zA-Z0-9_-]+$ ]] || die "Use the default or /srv/NAME or /mnt/NAME"
for n in "$root" "$swap" "$home" "$esp"; do [[ $n =~ ^(0|[1-9][0-9]{0,5})$ ]] || die "Invalid size"; done
(( root >= 16 && esp >= 512 )) || die "Minimum 16 GiB root and 512 MiB EFI"
first=$(blockdev --getsize64 "${disks[0]}")
second=$(blockdev --getsize64 "${disks[1]}")
(( first > (esp+128)*1048576 && first+second > (root+swap+home+1)*1073741824+esp*1048576 )) || die "Insufficient NVMe space"
echo "ERASE all partitions on these disks in order: EFI+LUKS, LUKS, three RAID$level members"
lsblk -dn -o PATH,SIZE,MODEL,SERIAL "${disks[@]}"
echo "$host $user $zone $locale $keymap SSH=$ssh EFI=${esp}MiB vg0 GiB: root=$root swap=$swap home=$home (0=rest) $fs storage=$mountpoint"
[[ ${1:-} == --install ]] || exit 0
[[ $EUID == 0 && -d /sys/firmware/efi/efivars && -e /etc/NIXOS ]] || die "Use a UEFI NixOS live system as root"
for cmd in nixos-install nixos-enter nixos-generate-config nix; do command -v "$cmd"; done
mkdir -p /mnt
if mountpoint -q /mnt || vgs vg0 >/dev/null 2>&1; then die "Target mount or VG already exists"; fi
[[ -z $(ls -A /mnt) && ! -e /dev/vg0 && ! -e /dev/md127 ]] || die "Need empty /mnt and free vg0 and md127"
for name in fast0 fast1 storage; do [[ ! -e /dev/mapper/$name ]] || die "$name taken"; done
tmp=$(mktemp -d)
cp "$TEMPLATE"/{flake.nix,flake.lock,install.sh,system.nix} "$tmp/"
nixos-generate-config --show-hardware-config --no-filesystems > "$tmp/hardware-configuration.nix"
settings() {
  jq -n --arg host "$host" --arg user "$user" --arg zone "$zone" --arg locale "$locale" \
    --arg keymap "$keymap" --argjson ssh "$ssh" --arg fs "$fs" --arg mount "$mountpoint" \
    --argjson size "$swap" --arg a "$1" --arg b "$2" --arg data "$3" --arg esp "$4" \
    '{$host,$user,$zone,$locale,$keymap,$ssh,$fs,$mount,$a,$b,$data,$esp,swap:($size>0)}' > "$tmp/settings.json"
}
settings a b data esp
export NIX_CONFIG="experimental-features = nix-command flakes"
nix eval --raw "path:$tmp#nixosConfigurations.base.config.system.build.toplevel.drvPath"
echo
read -r -p "Type ERASE ${disks[*]} to destroy all five disks: " confirm
[[ $confirm == "ERASE ${disks[*]}" ]] || die Cancelled
part() { if [[ $1 == *[0-9] ]]; then echo "${1}p$2"; else echo "$1$2"; fi; }
members=()
for i in 0 1 2 3 4; do
  d=${disks[i]}
  check_disk "$d"
  [[ $(lsblk -dnro MAJ:MIN,SIZE,SERIAL,WWN "$d")-$(cat "/sys/class/block/${d##*/}/diskseq") == "${ids[i]}" ]] || die "Disk changed"
  wipefs -a "$d"
  case $i in
    0) sgdisk -o -n "1:0:+${esp}M" -t 1:ef00 -n 2:0:0 -t 2:8309 "$d" ;;
    1) sgdisk -o -n 1:0:0 -t 1:8309 "$d" ;;
    *) sgdisk -o -n 1:0:0 -t 1:fd00 "$d"; members+=("$(part "$d" 1)") ;;
  esac
  udevadm settle
done
efi=$(part "${disks[0]}" 1)
a=$(part "${disks[0]}" 2)
b=$(part "${disks[1]}" 1)
md=/dev/md127
for p in "$efi" "$a" "$b" "${members[@]}"; do wipefs -a "$p"; done
mkfs.fat -F32 "$efi"
mdadm --create "$md" --metadata=1.2 --level="$level" --raid-devices=3 --run "${members[@]}"
unlock() {
  echo "Set and unlock LUKS2 password for $2"
  cryptsetup luksFormat --type luks2 --batch-mode --verify-passphrase "$1"
  cryptsetup open "$1" "$2"
  wipefs -a "/dev/mapper/$2"
}
unlock "$a" fast0
unlock "$b" fast1
unlock "$md" storage
pvcreate /dev/mapper/fast{0,1}
vgcreate vg0 /dev/mapper/fast{0,1}
lvcreate -L "${root}G" -n root vg0
if (( swap )); then lvcreate -L "${swap}G" -n swap vg0; mkswap /dev/vg0/swap; fi
if (( home )); then lvcreate -L "${home}G" -n home vg0; else lvcreate -l 100%FREE -n home vg0; fi
for dev in /dev/vg0/{root,home} /dev/mapper/storage; do "mkfs.$fs" "$dev"; done
mount /dev/vg0/root /mnt
mount --mkdir "$efi" /mnt/boot
mount --mkdir /dev/vg0/home /mnt/home
mount --mkdir /dev/mapper/storage "/mnt$mountpoint"
settings "$(cryptsetup luksUUID "$a")" "$(cryptsetup luksUUID "$b")" "$(cryptsetup luksUUID "$md")" "$(blkid -s UUID -o value "$efi")"
mkdir -p /mnt/etc
cp -r "$tmp" /mnt/etc/nixos
chmod -R u+w /mnt/etc/nixos
nixos-install --flake path:/mnt/etc/nixos#base --no-root-passwd
nixos-enter --root /mnt -c "chown $user:users /home/$user '$mountpoint' && passwd $user"
sync
echo "Installed. Check /proc/mdstat before rebooting."
