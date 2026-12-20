ui() { dialog --stdout --backtitle "AutoNixOS  |  $mode  |  Esc to cancel" --title "$1" "${@:2}"; }
menu() { ui "$1" --menu "$2" 0 0 0 "${@:3}"; }
notice() { ui AutoNixOS --msgbox "$1" 0 0; }
identity() {
  local seq metadata
  seq=$(cat "/sys/class/block/${1##*/}/diskseq") || return 1
  metadata=$(lsblk -dnro MAJ:MIN,SIZE,SERIAL,WWN "$1") || return 1
  echo "$metadata-$seq"
}
select_disks() {
  local d desc layout index reason excluded
  local -a options=()
  disks=()
  ids=()
  level=none
  layout=$(menu "System layout" "Each system disk uses LUKS2. Linear LVM has no redundancy." \
    single "One disk for root, home and optional swap" \
    dual "Combine two disks in one volume group" \
    five "Two NVMe drives and three SSDs in RAID5" \
    custom "Choose system disks and a separate RAID array")
  systems=1
  case $layout in
    dual|five) systems=2 ;;
    custom) systems=$(menu "System disks" "How many disks for encrypted LVM?" 1 "One boot disk" 2 "Boot disk plus a second disk") ;;
  esac
  count=0
  if [[ $layout == five ]]; then
    level=5
    count=3
  elif [[ $layout == custom ]]; then
    level=$(menu "Encrypted data array" "Choose a RAID level. Backups are still essential." \
      1 "Mirror (2 or more disks)" 5 "Single parity (3 or more)" 6 "Double parity (4 or more)" 0 "Stripe (2 or more, no redundancy)")
    count=2
    if [[ $level == 5 ]]; then count=3; elif [[ $level == 6 ]]; then count=4; fi
    count=$(menu "Array size" "Number of additional data disks" "$count" "Minimum for RAID$level" "$((count+1))" "One extra member" "$((count+2))" "Two extra members")
  fi
  local role
  for ((index=0; index<systems+count; index++)); do
    if (( index == 0 )); then role="Boot disk (EFI + system)"
    elif (( index < systems )); then role="Second system disk"
    else role="RAID$level member $((index-systems+1)) of $count"; fi
    options=()
    excluded=""
    while read -r d; do
      [[ " ${disks[*]} " != *" $d "* ]] || continue
      if ! reason=$(check_disk "$d" 2>&1); then
        excluded+=$'\n'"$reason"
        continue
      fi
      if [[ $layout == five ]]; then
        if (( index < 2 )); then [[ $d == /dev/nvme* ]] || continue
        else [[ $(lsblk -dnro ROTA "$d") == 0 ]] || continue; fi
      fi
      desc=$(lsblk -dno SIZE,MODEL,SERIAL "$d")
      options+=("$d" "$desc")
    done < <(lsblk -dnpo NAME)
    if (( ! ${#options[@]} )); then
      notice "No eligible disk for $role. For one VM disk choose Single. Five requires two NVMe drives and three SSDs. Check lsblk if the disk is missing.$excluded"
      return 0
    fi
    d=$(menu "$role" "Select a whole disk. Installation erases all partitions." "${options[@]}")
    disks+=("$d")
    desc=$(identity "$d")
    ids+=("$desc")
  done
  if (( systems+count == 1 )); then keys=shared; fi
  local bytes=0
  for ((index=0; index<systems; index++)); do
    bytes=$((bytes + $(blockdev --getsize64 "${disks[index]}")))
  done
  capacity=$((bytes/1073741824))
  root=128 swap=64 home=0 esp=1024
  if (( capacity < 220 )); then root=48 swap=8; fi
  if (( capacity < 70 )); then root=24 swap=2; fi
  if (( capacity < 32 )); then root=16 swap=0; fi
  if (( capacity < 19 )); then notice "Choose at least 19 GiB of system storage."; return 0; fi
  ready=true
}
validate() {
  local n
  [[ $host =~ ^[a-zA-Z][a-zA-Z0-9-]{0,61}[a-zA-Z0-9]$ ]] || die "Use a hostname of 2-63 letters, numbers or internal hyphens."
  [[ $user =~ ^[a-z_][a-z0-9_-]{0,30}$ ]] || die "Use lowercase letters, digits, underscore or hyphen for login."
  if getent passwd "$user" >/dev/null; then die "Choose an unused login"; fi
  [[ $mountpoint == "/home/$user/Storage" || $mountpoint =~ ^/(srv|mnt)/[a-zA-Z0-9_-]+$ ]] || die "Use /home/$user/Storage or /srv/NAME or /mnt/NAME"
  for n in "$root" "$swap" "$home" "$esp"; do [[ $n =~ ^(0|[1-9][0-9]{0,5})$ ]] || die "Sizes must be whole numbers"; done
  (( root >= 16 && esp >= 512 )) || die "Minimum 16 GiB root and 512 MiB EFI"
  (( $(blockdev --getsize64 "${disks[0]}") > (esp+128)*1048576 && capacity*1024 >= (root+swap+home+2)*1024+esp )) || die "Reduce volume sizes. Allow space for EFI, metadata and home."
}
summary() {
  local i role
  echo "$host | $user | $zone | $locale | $keymap | SSH $ssh"
  echo "Automatic GPT partitioning | $capacity GiB system | $keys disk passphrase(s)"
  echo "/boot   $esp MiB FAT32 on the first disk"
  echo "/       $root GiB $fs on encrypted LVM"
  if (( home )); then echo "/home   $home GiB $fs"; else echo "/home   Remaining space ($fs)"; fi
  if (( swap )); then echo "Swap    $swap GiB on encrypted LVM"; else echo "Swap    Disabled"; fi
  echo "Installation replaces all partitions on these disks:"
  if (( count )); then echo "RAID$level + LUKS2 at $mountpoint"; fi
  for i in "${!disks[@]}"; do
    role=System
    if (( i == 0 )); then role=Boot; elif (( i >= systems )); then role=Data; fi
    echo "$role: $(lsblk -dno PATH,SIZE,MODEL,SERIAL "${disks[i]}")"
  done
}
wizard() {
  local choice msg ready=false
  local -a extra
  keys=shared
  host=nixos user=owner zone=UTC locale=en_US.UTF-8 keymap=us ssh=false fs=ext4 mountpoint=/home/owner/Storage
  while true; do
    if [[ $ready == false ]]; then
      while [[ $ready == false ]]; do select_disks; done
      if msg=$( (validate) 2>&1); then
        if review_plan; then break; fi
      else
        notice "$msg"
      fi
    fi
    extra=()
    if (( count )); then extra=(storage "RAID$level at $mountpoint"); fi
    if (( systems+count > 1 )); then extra+=(keys "Disk passphrases: $keys"); else keys=shared; fi
    choice=$(menu "Configure your system" "Select a setting to edit. Zero means no swap or all remaining home space." \
      review "Review disk plan and settings" disks "Change disks (resets sizes) | $capacity GiB system" \
      login "Administrator: $user" host "Hostname: $host" fs "Filesystem: $fs" \
      root "Root: $root GiB" home "Home: $home GiB" swap "Swap: $swap GiB" esp "EFI: $esp MiB" \
      "${extra[@]}" zone "Timezone: $zone" locale "Locale: $locale" keymap "Keyboard: $keymap" ssh "Enable SSH: $ssh")
    case $choice in
      disks) ready=false ;;
      keys) keys=$(menu Encryption "LUKS2 passphrases" shared "One for all disks" separate "One per encrypted volume") ;;
      login)
        user=$(ui Login --inputbox "Administrator username" 0 50 "$user")
        if [[ $mountpoint == /home/* ]]; then mountpoint="/home/$user/Storage"; fi ;;
      storage) mountpoint=$(ui Storage --inputbox "Use /home/$user/Storage, /mnt/NAME or /srv/NAME" 0 60 "$mountpoint") ;;
      fs) fs=$(menu Filesystem "Root, home and data" ext4 "General purpose" xfs "Large files, cannot shrink") ;;
      ssh) if [[ $ssh == true ]]; then ssh=false; else ssh=true; fi ;;
      review)
        if ! msg=$( (validate) 2>&1); then notice "$msg"; continue; fi
        if review_plan; then break; fi ;;
      host|zone|locale|keymap|root|home|swap|esp)
        msg=$(ui "$choice" --inputbox "New value for $choice" 0 55 "${!choice}")
        printf -v "$choice" '%s' "$msg" ;;
      *) exit 1 ;;
    esac
  done
}

review_plan() {
  local file rc=0
  file=$(mktemp) || exit 1
  summary > "$file" || exit 1
  ui "Review | arrows scroll | $mode" --ok-label Continue --extra-button --extra-label Edit --textbox "$file" 0 0 || rc=$?
  rm -f "$file"
  case $rc in
    0) return 0 ;;
    3) return 1 ;;
    *) exit 1 ;;
  esac
}
