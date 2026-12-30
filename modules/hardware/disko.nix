{ inputs, ... }:
{
  flake-file.inputs.disko.url = "github:nix-community/disko";

  # Disks laid out by disko: the host sets `disko.devices` from its
  # `_disko-layout.nix`.
  flake.modules.nixos.disko =
    { lib, ... }:
    {
      imports = [ inputs.disko.nixosModules.disko ];

      # lib/disko-wait-for-partition.nix works around disko formatting a
      # partition before its link exists; this fires once disko waits itself.
      warnings = lib.optional (lib.hasInfix "udevadm wait" (builtins.readFile "${inputs.disko}/lib/types/gpt.nix")) "modules/hardware/disko.nix: disko now waits for partition links itself (udevadm wait in lib/types/gpt.nix); remove lib/disko-wait-for-partition.nix and its preCreateHook uses in the hosts' _disko-layout.nix, tests/disko-wait.nix and its checks.disko-wait entry in flake/vm-tests.nix, and this warning.";
    };
}
