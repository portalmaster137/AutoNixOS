# AutoNixOS

Boot the x86_64 NixOS 26.05 minimal ISO in UEFI mode with Secure Boot disabled. Connect to the internet and back up your disks. From an extracted copy of this repository run

```sh
sudo nix --extra-experimental-features 'nix-command flakes' run "path:$PWD"
```

This opens the read-only preview. Add `-- --list` for a plain disk inventory. To install from the current directory run

```sh
sudo nix --extra-experimental-features 'nix-command flakes' run "path:$PWD" -- --install
```

Once published, substitute `github:portalmaster137/AutoNixOS` for `"path:$PWD"`.

For the shortest setup, select **Single**, pick the disk, and review the automatic plan. Choose **Continue** to accept the defaults (administrator `owner`, hostname `nixos`, UTC, US keyboard, SSH off). Choose **Edit** to customize. No manual partitioning or mounting is required.

In install mode, enter and confirm your disk passphrase. One passphrase protects all selected encrypted volumes by default. Choose separate passphrases under Edit if preferred. Verify the disk names and type the displayed ERASE phrase only if all selected disks can be destroyed. AutoNixOS creates GPT partitions, formats EFI, builds any RAID array, creates LUKS2 and LVM volumes, formats and mounts the filesystems, verifies their device IDs, and runs nixos-install. Swap is formatted and configured for boot. Set the administrator password when prompted.

Use arrow keys and Enter to select a layout and disks. Tab switches buttons. Esc exits the wizard. For a VM choose Single, enable UEFI firmware and allocate at least 19 GiB (32 GiB recommended). Fixed VirtIO, virtual SCSI and Xen disks are accepted even when lsblk reports no transport. Mounted, active, USB, read-only and removable devices are excluded. Disconnect unrelated drives if possible.

| Layout | System | Separate encrypted data array |
| --- | --- | --- |
| Single | One disk | None |
| Dual | Two disks pooled with linear LVM | None |
| Five | Two NVMe drives | Three SSDs in RAID5 |
| Custom | One or two disks | RAID0 or RAID1 with 2–4 disks, RAID5 with 3–5, RAID6 with 4–6 |

The first disk holds the EFI partition. Each system disk uses LUKS2 under LVM. Loss of either disk in a pool can render the system unusable. RAID0 has no redundancy. RAID1 mirrors all members. RAID5 and RAID6 tolerate one and two member failures respectively. Back up separately.

Edit the administrator login, hostname, timezone, locale, keymap, SSH, filesystem and volume sizes from the settings menu. Changing the disk selection resets volume sizes. Smaller disks get smaller defaults. Zero swap disables it, zero home uses the remaining space. Choose ext4 or XFS. Data defaults to /home/LOGIN/Storage and also supports /srv/NAME or /mnt/NAME.

On the review screen, scroll with the arrows to verify roles and serial numbers. Tab to Edit to go back. Continue ends a preview or runs preflight checks in installation mode. Keep power and networking connected. Use a boot keymap compatible with the passphrases. All configured encrypted devices unlock during early boot. EFI is unencrypted. Use sudo after login.

* The source hardware and settings files are evaluation placeholders. Install mode generates hardware configuration and records actual UUIDs in /mnt/etc/nixos. After boot edit /etc/nixos and run `sudo nixos-rebuild switch --flake /etc/nixos#base`. Editing settings does not resize or reformat disks.

## Verification and interruption

Inspect `lsblk -f`, `findmnt -R /mnt`, `lvs` and `cat /proc/mdstat`. If using RAID, allow initial synchronization to finish, then reboot and remove the ISO. Keep offline copies of recovery material and data.

After an error do not repeat --install unless starting over. If the filesystems remain mounted and /mnt/etc/nixos is complete, fix the cause and retry `nixos-install --flake path:/mnt/etc/nixos#base --no-root-passwd`. Use `nixos-enter --root /mnt` to check ownership of the administrator home and storage directory, correct both to LOGIN:users and run `passwd LOGIN` before rebooting.

Run `bash test.sh` from the source directory for mocked planner, partitioning and mount checks. Physical installation and first boot have not been tested.
