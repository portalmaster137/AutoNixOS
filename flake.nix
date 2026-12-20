{
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
  outputs = { self, nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      installer = pkgs.writeShellApplication {
        name = "install-five";
        runtimeInputs = with pkgs; [
          dialog coreutils util-linux parted gptfdisk mdadm cryptsetup lvm2 dosfstools
          e2fsprogs xfsprogs systemd gnugrep gawk jq
        ];
        text = ''
          export TEMPLATE=${self}
          ${builtins.readFile ./wizard.sh}
          ${builtins.readFile ./storage.sh}
          ${builtins.readFile ./install.sh}
        '';
      };
    in {
      packages.${system}.default = installer;
      apps.${system}.default = {
        type = "app";
        program = "${installer}/bin/install-five";
      };
      nixosConfigurations.base = nixpkgs.lib.nixosSystem {
        inherit system;
        modules = [ ./system.nix ./hardware-configuration.nix ];
      };
    };
}
