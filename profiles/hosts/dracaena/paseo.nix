{
  flake.modules.nixos.dracaena =
    { config, ... }:
    let
      inherit (config.services.paseo) listenAddress;
      port = toString config.services.paseo.port;
    in
    {
      services.paseo = {
        user = "snowflake";
        hostnames = [ config.tailnet.dracaena ];
        environment.PASEO_WEB_UI_ENABLED = "true";
      };

      # On Paseo's own port: Xray listens on 443. Risk accepted: every device
      # the tailnet ACL lets reach this port controls agents, and so a shell,
      # as snowflake, and so does every process on this host. Xray's clients do
      # not, although Xray connects where they ask: its `freedom` outbound
      # refuses private addresses unless the `xray.json` secret allows them.
      services.tailscale.serve = {
        enable = true;
        services.paseo.endpoints."https:${port}" = "http://${listenAddress}:${port}";
      };
    };

  # Paseo's orchestration skills (what the UI's "Install" would copy), from the
  # source of the packaged Paseo so they match the daemon; nixpkgs' package
  # leaves them out. Skills are global to the user.
  flake.modules.homeManager.dracaena =
    { pkgs, ... }:
    {
      skills.sources.paseo = "${pkgs.paseo.src}/skills";
    };
}
