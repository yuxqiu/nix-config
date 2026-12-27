{
  flake.modules.nixos.ficus = {
    # extlinux copies the device tree directory with every kernel (boot.nix).
    # The kernel's own holds every board's (120 MB in 6.18); the Pi 4's alone
    # is 40 KB.
    hardware.deviceTree.filter = "bcm2711-rpi-4-b.dtb";
  };
}
