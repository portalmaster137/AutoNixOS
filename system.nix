{ pkgs, lib, ... }:
let
  s = builtins.fromJSON (builtins.readFile ./settings.json);
  uuid = id: "/dev/disk/by-uuid/${id}";
in {
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.initrd.systemd.enable = true;
  boot.initrd.availableKernelModules = [ "virtio_pci" "virtio_blk" "virtio_scsi" "nvme" "ahci" "sd_mod" "raid456" "raid1" "raid0" ];
  boot.swraid.enable = s.data != "";
  boot.swraid.mdadmConf = "HOMEHOST <ignore>\nMAILADDR root";
  boot.initrd.luks.devices = {
    fast0.device = uuid s.a;
  } // lib.optionalAttrs (s.b != "") {
    fast1.device = uuid s.b;
  } // lib.optionalAttrs (s.data != "") {
    storage.device = uuid s.data;
  };
  fileSystems = {
    "/" = { device = "/dev/vg0/root"; fsType = s.fs; };
    "/boot" = { device = uuid s.esp; fsType = "vfat"; options = [ "umask=0077" ]; };
    "/home" = { device = "/dev/vg0/home"; fsType = s.fs; };
  } // lib.optionalAttrs (s.data != "") {
    ${s.mount} = { device = "/dev/mapper/storage"; fsType = s.fs; };
  };
  swapDevices = lib.optional s.swap { device = "/dev/vg0/swap"; };
  networking.hostName = s.host;
  networking.networkmanager.enable = true;
  time.timeZone = s.zone;
  i18n.defaultLocale = s.locale;
  console.keyMap = s.keymap;
  users.users.${s.user} = {
    isNormalUser = true;
    extraGroups = [ "wheel" "networkmanager" ];
    initialHashedPassword = "!";
  };
  services.openssh.enable = s.ssh;
  services.openssh.settings.PermitRootLogin = "no";
  environment.systemPackages = with pkgs; [ git vim mdadm cryptsetup lvm2 ];
  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  system.stateVersion = "26.05";
}
