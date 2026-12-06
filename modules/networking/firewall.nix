{
  flake.modules.nixos.firewall = {
    # NixOS's default, written out: a module that turns the firewall off
    # conflicts with this and fails evaluation.
    networking.firewall.enable = true;
  };
}
