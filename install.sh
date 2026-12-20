die() { echo "$*" >&2; exit 1; }
check_disk() {
  local d=$1 info node types mounts nodes kind ro rm transport device_path
  info=$(lsblk -dnro TYPE,RO,RM,TRAN "$d") || die "Cannot read $d"
  read -r kind ro rm transport <<< "$info"
  [[ $kind == disk ]] || die "$d is not a whole disk"
  [[ $ro == 0 && $rm == 0 ]] || die "$d is read-only or removable"
  case $transport in
    nvme|sata|ata|sas) ;;
    ""|virtio|scsi|xen|ide)
      # VirtIO, Xen and virtual SCSI controllers may leave TRAN empty.
      [[ $d =~ ^/dev/(vd|xvd|sd|hd)[a-z]+$ ]] || die "$d has unknown transport"
      device_path=$(realpath -e "/sys/class/block/${d##*/}") || die "Cannot verify $d"
      [[ $device_path != */usb[0-9]*/* ]] || die "$d is USB attached" ;;
    *) die "$d uses excluded transport $transport" ;;
  esac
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
if findmnt -rn -o TARGET | grep -E '^/mnt(/|$)' || mountpoint -q /mnt || vgs vg0 >/dev/null 2>&1; then die "Target mount or VG already exists"; fi
[[ -z $(ls -A /mnt) && ! -e /dev/vg0 ]] || die "Need empty /mnt and free vg0"
names=(fast0)
if (( systems == 2 )); then names+=(fast1); fi
if (( count )); then
  [[ ! -e /dev/md127 ]] || die "md127 already in use"
  names+=(storage)
fi
for name in "${names[@]}"; do [[ ! -e /dev/mapper/$name ]] || die "$name taken"; done
tmp=$(mktemp -d)
cp "$TEMPLATE"/{flake.nix,flake.lock,install.sh,storage.sh,wizard.sh,system.nix} "$tmp/"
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
set +x
declare -A secrets=()
read_passphrases
confirm=$(ui "Permanent data loss" --inputbox "All partitions on the selected disks will be destroyed. Type exactly:\nERASE ${disks[*]}" 0 74)
[[ $confirm == "ERASE ${disks[*]}" ]] || die Cancelled
prepare_storage
mkdir -p /mnt/etc
cp -r "$tmp" /mnt/etc/nixos
chmod -R u+w /mnt/etc/nixos
echo "[5/5] Installing NixOS. Set the password for $user when prompted."
nixos-install --flake path:/mnt/etc/nixos#base --no-root-passwd
nixos-enter --root /mnt -c "chown $user:users /home/$user '$mountpoint' && passwd $user"
sync
echo "Installed. Reboot when ready. If using RAID, check /proc/mdstat first."
