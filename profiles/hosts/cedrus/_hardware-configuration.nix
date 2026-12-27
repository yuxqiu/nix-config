# Hardware detected by `nixos-generate-config --no-filesystems`: kernel
# modules only. A regenerated file replaces it whole. flake/nixos.nix imports
# it into this host; mounts are in disks.nix, the boot loader in boot.nix and
# hardware choices made by hand in hardware.nix.
{ modulesPath, ... }:
{
  imports = [ (modulesPath + "/installer/scan/not-detected.nix") ];

  boot.initrd.availableKernelModules = [
    "xhci_pci"
    "thunderbolt"
    "nvme"
    "usb_storage"
    "sd_mod"
    "rtsx_pci_sdmmc"
  ];
  boot.kernelModules = [ "kvm-intel" ];
}
