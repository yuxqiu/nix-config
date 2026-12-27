{
  flake.modules.nixos.cedrus =
    { config, ... }:
    {
      # The btrfs subvolume @persist (disks.nix); kept paths are bind-mounted
      # from the same paths under it.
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
