{ config, inputs, ... }:
{
  perSystem =
    { pkgs, self', ... }:
    {
      # VM tests: nix build .#checks.<system>.<name> (sops-pq, sops-pq-install, ephemeral-root, desktop-convert, xray-proxy-specialisation)
      checks.sops-pq = import ../tests/sops-pq.nix {
        inherit pkgs;
        nixosSops = config.flake.modules.nixos.sops;
        genericBase = config.flake.modules.generic.base;
      };
      checks.sops-pq-install = import ../tests/sops-pq-install.nix {
        inherit pkgs;
        nixosSops = config.flake.modules.nixos.sops;
        genericBase = config.flake.modules.generic.base;
        inherit (inputs.disko.nixosModules) disko;
      };
      checks.desktop-convert = import ../tests/desktop-convert.nix {
        inherit pkgs;
        nixosEphemeralRoot = config.flake.modules.nixos.ephemeral-root;
        nixosBase = config.flake.modules.nixos.base;
        genericBase = config.flake.modules.generic.base;
      };
      checks.disko-wait = import ../tests/disko-wait.nix {
        inherit pkgs;
        inherit (inputs.disko.nixosModules) disko;
      };
      checks.ephemeral-root = import ../tests/ephemeral-root.nix {
        inherit pkgs;
        nixosEphemeralRoot = config.flake.modules.nixos.ephemeral-root;
        nixosBase = config.flake.modules.nixos.base;
        genericBase = config.flake.modules.generic.base;
      };
      # xray.nix and specialisation.nix are imported as files: their flake
      # modules are parts of `nixos.cedrus` and `nixos.base`, which bring the
      # whole host or base along.
      checks.xray-proxy-specialisation = import ../tests/xray-proxy-specialisation.nix {
        inherit pkgs;
        nixosXray = (import ../profiles/hosts/cedrus/xray.nix).flake.modules.nixos.cedrus;
        nixosDns = config.flake.modules.nixos.dns;
        nixosSpecialisation = (import ../modules/base/nixos/specialisation.nix).flake.modules.nixos.base;
        inherit (self'.packages) os-spec os-switch;
      };
    };
}
