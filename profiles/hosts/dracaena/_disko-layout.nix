# dracaena's disk layout, as `disko.devices`: an ESP and one btrfs partition
# holding the store and the kept state (`storage`) as separate subvolumes, so
# neither mount depends on the other at shutdown. disko.nix uses it for the
# host; tests/disko-wait.nix formats it in a VM.
{ device, storage }:
let
  # Runs before each filesystem is made (disko's `preCreateHook`).
  # disko formats a partition through its /dev/disk/by-partlabel link right
  # after `udevadm settle`, which only checks that udevd's queue is empty,
  # not that it has received every event the kernel sent. Creating the second
  # partition re-reads the table; udev removes and re-adds the first one's
  # link, so in the kexec installer mkfs found it missing ("unable to open
  # /dev/disk/by-partlabel/disk-main-ESP", nix-community/disko#739). Wait for
  # that exact link instead: disko sets $device before running this hook.
  # 120 s is disko's own settle timeout. The message tells
  # tests/disko-wait.nix which waits ran.
  waitForPartition = ''udevadm wait --timeout=120 "$device" && echo "waited for $device" >&2'';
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
