{
  flake.modules.nixos.ficus = {
    services.tailscale = {
      # Exit node: tailnet devices that pick ficus send their internet
      # traffic out through the home connection. "server" turns on IPv4 and
      # IPv6 forwarding and loose reverse-path filtering (upstream
      # services/networking/tailscale.nix). The admin console must approve
      # the exit node once (docs/ficus.md).
      useRoutingFeatures = "server";
      extraSetFlags = [ "--advertise-exit-node" ];
    };
  };
}
