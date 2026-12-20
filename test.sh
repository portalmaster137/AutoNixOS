#!/usr/bin/env bash
set -euo pipefail
source wizard.sh
identity() { echo "$1"; }
blockdev() { echo 500000000000; }
getent() { return 1; }
lsblk() {
  case "$2" in
    TYPE,*) echo 'disk 0 0 nvme' ;;
    TYPE) echo disk ;;
    ROTA) echo 0 ;;
    MOUNTPOINTS) echo "${busy:-}" ;;
    NAME) printf '%s\n' /dev/nvme55n1 /dev/nvme56n1 /dev/sdxx /dev/sdxy /dev/sdxz ;;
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
run() { printf '%s\n' "$@" review | plan; }
run single "$a" | grep Boot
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
