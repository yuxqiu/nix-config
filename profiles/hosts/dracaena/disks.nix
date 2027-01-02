{
  flake.modules.nixos.dracaena =
    { config, ... }:
    let
      inherit (config.persistence) storage;
    in
    {
      # Root on tmpfs is set by nixos.persistence.
      disko.devices = import ./_disko-layout.nix {
        device = "/dev/sda";
        inherit storage;
      };
    };
}
