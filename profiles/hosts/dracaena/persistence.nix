{
  flake.modules.nixos.dracaena = {
    # The btrfs subvolume @persist (_disko-layout.nix); kept paths are bind-mounted
    # from the same paths under it.
    persistence.storage = "/persist";
  };
}
