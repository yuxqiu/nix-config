{
  # Boots the way nixpkgs' aarch64 SD image does: the Pi firmware starts
  # U-Boot, which reads the extlinux menu that the upstream boot loader writes
  # to /boot. /boot is the FAT partition the firmware boots from
  # (_disko-layout.nix, which also copies the firmware there; disks.nix).
  flake.modules.nixos.ficus = {
    boot.loader.grub.enable = false;
    boot.loader.generic-extlinux-compatible = {
      enable = true;
      # The boot partition holds about nine kernels (_disko-layout.nix). Five
      # generations (owner's choice) leave room for kernels and initrds to
      # grow even when each generation has its own kernel.
      configurationLimit = 5;
    };
  };
}
