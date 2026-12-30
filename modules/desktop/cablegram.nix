{ inputs, ... }:
{
  flake-file.inputs.cablegram.url = "github:yuxqiu/cablegram?ref=v0.3.1";

  # Root helper that reads USB-C power contracts from UCSI debugfs, so the
  # cards can show charging watts. Needs debugfs, so no kernel lockdown.
  flake.modules.nixos.cablegram = {
    imports = [ inputs.cablegram.nixosModules.default ];

    services.cablegram-powerd.enable = true;
  };

  # Card at the screen edge on USB-C plug. Without `sides`, each card goes to
  # the edge the firmware reports in /sys/class/typec/<port>/physical_location.
  flake.modules.homeManager.cablegram = {
    imports = [ inputs.cablegram.homeManagerModules.default ];

    services.cablegram = {
      enable = true;
      # Needs a compositor with ext-background-effect-v1 (niri 26.04+);
      # cablegram draws plain cards where that is missing.
      blur = true;
    };
  };
}
