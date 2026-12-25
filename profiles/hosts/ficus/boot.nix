{
  # Boots the way nixpkgs' aarch64 SD image does: the Pi firmware starts
  # U-Boot, which reads the extlinux menu that the upstream boot loader writes
  # to /boot. /boot is the FAT partition the firmware boots from
  # (_disko-layout.nix, which also copies the firmware there; disko.nix).
  flake.modules.nixos.ficus = {
    boot.loader.grub.enable = false;
    boot.loader.generic-extlinux-compatible.enable = true;

    # extlinux copies the device tree directory with every kernel. The
    # kernel's own holds every board's (120 MB in 6.18); the Pi 4's alone
    # is 40 KB.
    hardware.deviceTree.filter = "bcm2711-rpi-4-b.dtb";
  };
}
