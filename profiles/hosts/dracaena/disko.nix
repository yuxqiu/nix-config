{ inputs, ... }:
{
  flake.modules.nixos.dracaena =
    { config, lib, ... }:
    let
      inherit (config.persistence) storage;
    in
    {
      imports = [ inputs.disko.nixosModules.disko ];

      warnings = lib.optional (lib.hasInfix "udevadm wait" (builtins.readFile "${inputs.disko}/lib/types/gpt.nix")) "disko.nix: disko now waits for partition links itself (udevadm wait in lib/types/gpt.nix); remove waitForPartition and its preCreateHook uses from _disko-layout.nix, tests/disko-wait.nix and its checks.disko-wait entry in flake/vm-tests.nix, and this warning.";

      # Root on tmpfs is set by nixos.ephemeral-root.
      disko.devices = import ./_disko-layout.nix {
        device = "/dev/sda";
        inherit storage;
      };
      fileSystems.${storage}.neededForBoot = true;
    };
}
