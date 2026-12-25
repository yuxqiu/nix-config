# A disko `preCreateHook` that waits for the partition's link before the
# filesystem is made, for every disko layout here.
#
# disko formats a partition through its /dev/disk/by-partlabel link right
# after `udevadm settle`, which only checks that udevd's queue is empty, not
# that it has received every event the kernel sent. Creating the next
# partition re-reads the table; udev removes and re-adds the earlier ones'
# links, so mkfs can find the link missing ("unable to open
# /dev/disk/by-partlabel/disk-main-ESP", nix-community/disko#739). Waiting for
# that exact link avoids it: disko sets $device before running the hook.
# 120 s is disko's own settle timeout. A timeout stops the script (disko runs
# it with `set -e`). The message tells the tests which waits ran.
''
  udevadm wait --timeout=120 "$device"
  echo "waited for $device" >&2
''
