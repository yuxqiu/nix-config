{
  flake.modules.nixos.ficus =
    { config, pkgs, ... }:
    let
      inherit (config.persistence) storage;
      # The SD image's firmware partition (Pi firmware, config.txt, U-Boot,
      # device trees), made by nixpkgs' own commands so it follows nixpkgs.
      # They copy into ./firmware, as in the image build (sd-image.nix).
      sdImage = pkgs.nixos {
        imports = [ "${pkgs.path}/nixos/modules/installer/sd-card/sd-image-aarch64.nix" ];
      };
      firmware = pkgs.runCommand "raspberry-pi-firmware" { } ''
        mkdir firmware
        ${sdImage.config.sdImage.populateFirmwareCommands}
        cp -r firmware $out
      '';
    in
    {
      # Root on tmpfs is set by nixos.ephemeral-root. The Pi 4's microSD slot;
      # os-flash maps the disk to the card reader it writes.
      disko.devices = import ./_disko-layout.nix {
        device = "/dev/mmcblk0";
        inherit storage firmware;
      };

      # The boot partition holds about nine kernels (_disko-layout.nix). Five
      # generations (owner's choice) leave room for kernels and initrds to
      # grow even when each generation has its own kernel.
      boot.loader.generic-extlinux-compatible.configurationLimit = 5;
    };
}
