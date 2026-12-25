# dracaena's disk layout, as `disko.devices`: an ESP and one btrfs partition
# holding the store and the kept state (`storage`) as separate subvolumes, so
# neither mount depends on the other at shutdown. disko.nix uses it for the
# host; tests/disko-wait.nix formats it in a VM.
{ device, storage }:
let
  waitForPartition = import ../../../lib/disko-wait-for-partition.nix;
in
{
  disk.main = {
    inherit device;
    type = "disk";
    content = {
      type = "gpt";
      partitions = {
        ESP = {
          size = "512M";
          type = "EF00";
          content = {
            type = "filesystem";
            format = "vfat";
            mountpoint = "/boot";
            # Only root reads the boot loader's random seed.
            mountOptions = [ "umask=0077" ];
            preCreateHook = waitForPartition;
          };
        };
        root = {
          size = "100%";
          content = {
            type = "btrfs";
            preCreateHook = waitForPartition;
            subvolumes = {
              "@nix" = {
                mountpoint = "/nix";
                mountOptions = [
                  "compress=zstd"
                  "noatime"
                ];
              };
              "@persist" = {
                mountpoint = storage;
                mountOptions = [
                  "compress=zstd"
                  "noatime"
                ];
              };
            };
          };
        };
      };
    };
  };
}
