#!/usr/bin/env bash
set -eu
# Only exercise the planner. Fake block metadata, never call disk tools.
realpath() { echo "$2"; }
blockdev() { echo 500000000000; }
cat() { echo 42; }
getent() { return 1; }
lsblk() {
  case "$2" in
    TYPE,*) echo 'disk 0 0 0 nvme' ;;
    TYPE) echo disk ;;
    MOUNTPOINTS) echo "${busy:-}" ;;
    NAME) echo "$3" ;;
    *) echo inventory ;;
  esac
}
run_plan() ( set -euo pipefail; source ./install.sh )
inputs() {
  printf '/dev/nvme55n1\n/dev/nvme56n1\n/dev/sdxx\n/dev/sdxy\n/dev/%s\n' "$1"
  printf '\n%.0s' {1..13}
}
inputs sdxz | run_plan | grep RAID5
if inputs sdxx | run_plan; then exit 1; fi
if inputs sdxz | busy=/boot run_plan; then exit 1; fi
