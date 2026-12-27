let
  luksName = "cryptroot";
  btrfsSubvolume = subvolume: {
    device = "/dev/mapper/${luksName}";
    fsType = "btrfs";
    # zstd at its default level (3), and no access-time writes on reads,
    # which on btrfs also unshare snapshotted metadata (btrfs(5), noatime).
    options = [
      "subvol=${subvolume}"
      "compress=zstd"
      "noatime"
    ];
  };
in
{
  flake.modules.nixos.cedrus =
    { config, ... }:
    {
      # One LUKS2 partition holding btrfs: the store in @nix, kept paths in
      # @persist. The partition is nvme0n1p5, named by its PARTUUID, which
      # belongs to the GPT entry and survives reformatting.
      boot.initrd.luks.devices.${luksName} = {
        device = "/dev/disk/by-partuuid/6a3691c5-09c3-4b49-82d4-c7845370656f";
        # No TRIM through the encryption, so the drive never learns which
        # blocks are free, which would show the filesystem's type and used
        # space (cryptsetup-open(8), --allow-discards: "If in doubt, do not
        # use it"). Hence no nixos.fstrim on this host.
        allowDiscards = false;
      };
      # NixOS mounts /nix in the initrd on its own (pathsNeededForBoot,
      # nixos/lib/utils.nix).
      fileSystems."/nix" = btrfsSubvolume "@nix";
      # nixos.ephemeral-root mounts the storage in the initrd.
      fileSystems."/persist" = btrfsSubvolume "@persist";
      persistence.storage = "/persist";

      # Users are immutable; the login password is a hash in sops, decrypted
      # before users are created.
      sops.secrets.yuxqiu-password.neededForUsers = true;
      users.users.yuxqiu.hashedPasswordFile = config.sops.secrets.yuxqiu-password.path;

      # Gurobi's license, in one of its default locations.
      persistence.directories = [ "/opt/gurobi" ];
    };

  flake.modules.homeManager.cedrus = {
    persistence.directories = [
      "Documents"
      "Desktop"
      "Downloads"
      "Pictures"
      "Videos"
      "Games"
      ".dotfiles"
      ".local/share/Trash"
    ];
  };
}
