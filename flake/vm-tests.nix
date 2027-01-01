{ config, inputs, ... }:
{
  flake-file.inputs.disko.url = "github:nix-community/disko";

  perSystem =
    { pkgs, self', ... }:
    {
      # VM tests: nix build .#checks.<system>.<name>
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
      checks.ficus-disko = import ../tests/ficus-disko.nix {
        inherit pkgs;
        inherit (inputs.disko.nixosModules) disko;
      };
      # ficus/console.nix is imported as a file: its flake module is part
      # of `nixos.ficus`, which brings the whole host along.
      checks.ficus-console = import ../tests/ficus-console.nix {
        inherit pkgs;
        nixosConsole = (import ../profiles/hosts/ficus/console.nix).flake.modules.nixos.ficus;
      };
      checks.sshd = import ../tests/sshd.nix {
        inherit pkgs;
        nixosEphemeralRoot = config.flake.modules.nixos.ephemeral-root;
        nixosBase = config.flake.modules.nixos.base;
        genericBase = config.flake.modules.generic.base;
        nixosSshd = config.flake.modules.nixos.sshd;
      };
      checks.pass-ssh = import ../tests/pass-ssh.nix {
        inherit pkgs;
        homeManagerOpensshAgent = config.flake.modules.homeManager.openssh-agent;
        genericBase = config.flake.modules.generic.base;
        inherit (inputs.home-manager.nixosModules) home-manager;
        sshure = inputs.sshure.packages.${pkgs.stdenv.hostPlatform.system}.default;
      };
      checks.ephemeral-root = import ../tests/ephemeral-root.nix {
        inherit pkgs;
        nixosEphemeralRoot = config.flake.modules.nixos.ephemeral-root;
        nixosBase = config.flake.modules.nixos.base;
        genericBase = config.flake.modules.generic.base;
      };
      # cedrus/xray.nix and specialisation.nix are imported as files: their
      # flake modules are parts of `nixos.cedrus` and `nixos.base`, which bring
      # the whole host or base along. cedrus/xray.nix brings `nixos.xray`.
      checks.xray-proxy-specialisation = import ../tests/xray-proxy-specialisation.nix {
        inherit pkgs;
        nixosXray =
          (import ../profiles/hosts/cedrus/xray.nix { inherit config; }).flake.modules.nixos.cedrus;
        nixosDns = config.flake.modules.nixos.dns;
        nixosSpecialisation = (import ../modules/base/nixos/specialisation.nix).flake.modules.nixos.base;
        inherit (self'.packages) os-spec os-switch;
      };
      # No VM.
      checks.nix-bwrapper-permissions = pkgs.callPackage ../tests/nix-bwrapper-permissions.nix { };
      checks.nix-bwrapper-forward-files = pkgs.callPackage ../tests/nix-bwrapper-forward-files.nix { };
      # vm-run/_namespaces.nix is a package file, not a module; `guest` holds
      # the values its helpers read.
      checks.vm-run-mounts = import ../tests/vm-run-mounts.nix {
        inherit pkgs;
        vmRunNamespaces = pkgs.callPackage ../modules/virtualization/vm-run/_namespaces.nix {
          guest = {
            dns = "169.254.1.1";
            uid = 1000;
            gid = 100;
          };
        };
      };
    };
}
