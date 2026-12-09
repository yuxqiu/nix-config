{
  flake.modules.nixos.localsend = {
    programs.localsend = {
      enable = true;
      # Closed by default; `firewall-port localsend open` opens it until the
      # next reboot or firewall reload.
      openFirewall = false;
    };

    # LocalSend's default port, TCP for transfers and UDP for multicast
    # discovery; nixpkgs' programs.localsend opens the same one (firewallPort in
    # nixos/modules/programs/localsend.nix).
    networking.firewall.onDemandPorts.localsend = {
      tcp = [ 53317 ];
      udp = [ 53317 ];
    };
  };
}
