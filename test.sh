#!/usr/bin/env bash
set -euo pipefail
source wizard.sh
realpath() { echo "/sys/devices/${bus:-pci0000}/block/${2##*/}"; }
identity() { echo "$1"; }
blockdev() { echo 500000000000; }
getent() { return 1; }
lsblk() {
  case "$2" in
    TYPE,*) echo "${metadata:-disk 0 0 nvme}" ;;
    TYPE) echo disk ;;
    ROTA) echo 0 ;;
    MOUNTPOINTS) echo "${busy:-}" ;;
    NAME) if [[ -n ${vm_disk:-} ]]; then echo "$vm_disk"; return; fi
      printf '%s\n' /dev/nvme55n1 /dev/nvme56n1 /dev/sdxx /dev/sdxy /dev/sdxz ;;
    *) echo "$3" ;;
  esac
}
review_plan() { return 0; }
notice() { echo "$1" >&2; exit 2; }
menu() {
  local response
  read -r response || exit 1
  shift 2
  while (( $# )); do
    if [[ $response == "$1" ]]; then echo "$response"; return; fi
    shift 2
  done
  exit 1
}
plan() ( set -e; source install.sh )
a=/dev/nvme55n1 b=/dev/nvme56n1
run() { printf '%s\n' "$@" | plan; }
run single "$a" | grep Boot
for vm in /dev/vda /dev/sda /dev/xvda; do
  vm_disk=$vm metadata='disk 0 0 ' run single "$vm" | grep "Boot: $vm"
done
vm_disk=/dev/vda metadata='disk 0 0 virtio' run single /dev/vda | grep Boot
for rejected in 'disk 0 0 usb' 'disk 0 1 ' 'disk 1 0 ' 'rom 0 0 '; do
  if vm_disk=/dev/sda metadata="$rejected" run single /dev/sda; then exit 1; fi
done
if vm_disk=/dev/sda metadata='disk 0 0 ' bus=usb1 run single /dev/sda; then exit 1; fi
run dual "$a" "$b" | grep System
run five "$a" "$b" /dev/sdxx /dev/sdxy /dev/sdxz | grep RAID5
run custom 1 1 2 "$a" /dev/sdxx /dev/sdxy | grep RAID1
set +e
run dual "$a" "$a"
duplicate=$?
busy=/boot run single "$a"
mounted=$?
set -e
(( duplicate != 0 && mounted != 0 ))

# Run the actual storage sequence with no external programs available.
source storage.sh
simulate() (
  set -e
  PATH=/nonexistent
  hash -r
  check_disk() { :; }
  die() { echo "$*" >&2; exit 7; }
  lsblk() { echo 8:1; }
  findmnt() { echo "${actual_device:-8:1}"; }
  blkid() { echo EFI; }
  cryptsetup() {
    if [[ $1 == luksUUID ]]; then echo "id-$2"; return; fi
    local input=""
    IFS= read -r input || :
    [[ $input == 'mock secret' ]] || exit 8
    echo "cryptsetup $*"
  }
  for tool in wipefs sgdisk partprobe udevadm mkfs.fat mdadm pvcreate vgcreate lvcreate mkswap mkfs.ext4 mkfs.xfs mount settings; do
    eval "$tool() { echo \"$tool \$*\"; }"
  done
  declare -A secrets=([shared]='mock secret')
  keys=shared esp=1024 root=48 home=0 swap=0 fs=ext4
  systems=1 count=0 user=owner mountpoint=/home/owner/Storage
  disks=(/dev/testa)
  if [[ $1 == five ]]; then
    disks=(/dev/nvme55n1 /dev/nvme56n1 /dev/testa /dev/testb /dev/testc)
    systems=2 count=3 level=5 swap=8 fs=xfs
  fi
  ids=("${disks[@]}")
  b="" data=""
  prepare_storage
)
single=$(simulate single)
grep -F 'mount --mkdir /dev/testa1 /mnt/boot' <<< "$single"
grep -F 'mount --mkdir /dev/vg0/root /mnt' <<< "$single"
grep -F 'mount --mkdir /dev/vg0/home /mnt/home' <<< "$single"
[[ $single != *mdadm* && $single != *mkswap* ]]
five=$(simulate five)
grep -F 'mdadm --create /dev/md127 --metadata=1.2 --level=5 --raid-devices=3 --run /dev/testa1 /dev/testb1 /dev/testc1' <<< "$five"
grep -F 'mount --mkdir /dev/mapper/storage /mnt/home/owner/Storage' <<< "$five"
grep -F 'settings id-/dev/nvme55n1p2 id-/dev/nvme56n1p1 id-/dev/md127 EFI' <<< "$five"
set +e
actual_device=8:2 simulate single >/dev/null
rc=$?
set -e
(( rc == 7 ))
echo "Planner and storage tests passed."
