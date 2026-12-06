{
  flake.modules.nixos.cedrus = {
    services.tailscale = {
      # No OpenSSH here: Tailscale SSH is this host's ssh server, reached over
      # the tailnet only.
      extraUpFlags = [ "--ssh" ];
      # The services are set by the files that run them (nogon.nix).
      serve.enable = true;
    };
  };
}
