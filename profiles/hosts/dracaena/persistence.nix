{
  flake.modules.nixos.dracaena = {
    # The btrfs subvolume @persist (_disko-layout.nix); kept paths are bind-mounted
    # from the same paths under it.
    persistence.storage = "/persist";
  };

  flake.modules.homeManager.dracaena = {
    # The repositories agents work on. Anything else in the home that no module
    # keeps is on the tmpfs root: it takes memory and is gone after a reboot.
    persistence.directories = [ "dev" ];
  };
}
