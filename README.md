# Five-drive NixOS installer

Use the x86_64 NixOS 26.05 minimal ISO, booted in UEFI mode with Secure Boot disabled, a network connection and a local keyboard. Back up every target first. Copy the archive onto separate USB media. Mount that media outside /mnt, for example at /media, then run

```sh
sudo -i
cd /tmp
tar xzf /media/nixos-five.tar.gz
cd nixos-five
export NIX_CONFIG="experimental-features = nix-command flakes"
nix run "path:$PWD" -- --list
nix run "path:$PWD"
```

The second command previews the plan. Enter whole disk paths or /dev/disk/by-id links. Check serial numbers. Disconnect unrelated disks if possible. Active arrays, mounted filesystems, swap and mapped volumes must be offline on selected disks. USB and rotational drives are excluded. Use the following command to repeat the prompts and install.

```sh
nix run "path:$PWD" -- --install
```

Review the final disk order and type the displayed ERASE phrase only if all five can be destroyed. Keep power and networking connected. Enter and verify each encryption password and reenter it to unlock. Set the administrator password at the end. Root has no password. Use sudo after login. The live keyboard layout applies during setup. Choose a boot keymap compatible with your passphrases.

## Defaults and alternatives

* First NVMe has a 1024 MiB FAT EFI partition mounted at /boot for systemd-boot. The rest and the second NVMe each have independent LUKS2 containers. Linear LVM vg0 spans both. Root takes 128 GiB, swap 64 GiB and home the remainder. Zero disables swap or assigns all remaining space to home. A fixed home size can reserve VG space. Loss of either NVMe can render the system unusable.
* Three SSD partitions form Linux MD RAID5 with LUKS2 above MD. Budget roughly twice the smallest SSD size. RAID1 gives three copies. RAID0 loses the array on any member failure. RAID is no substitute for a backup. Storage mounts at /home/LOGIN/Storage or a named directory under /srv or /mnt. Choose ext4 or XFS for all three filesystems.
* Set hostname, administrator, timezone, locale, console keymap and SSH. NetworkManager is enabled. All three encrypted devices unlock during early boot, so missing storage can block startup. EFI is unencrypted. No passwords go into the flake.
* The source hardware and settings files are evaluation placeholders. Install mode generates hardware configuration and records actual UUIDs in /mnt/etc/nixos. After boot edit /etc/nixos and run `sudo nixos-rebuild switch --flake /etc/nixos#base`. Editing settings does not resize or reformat disks.

## Verification and interruption

Inspect `lsblk -f`, `findmnt -R /mnt`, `lvs` and `cat /proc/mdstat`. Allow initial RAID synchronization to finish, then reboot and remove the ISO. Keep offline copies of recovery material and data.

After an error do not repeat --install unless starting over. If the filesystems remain mounted and /mnt/etc/nixos is complete, fix the cause and retry `nixos-install --flake path:/mnt/etc/nixos#base --no-root-passwd`. Use `nixos-enter --root /mnt` to check ownership of the administrator home and storage directory, correct both to LOGIN:users and run `passwd LOGIN` before rebooting.

Run `bash test.sh` from the source directory for mocked planner checks. Physical installation and first boot have not been tested.
