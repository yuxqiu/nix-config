{
  # The coordinator: this daemon also serves the web UI at the tailnet URL,
  # where the other hosts are added.
  flake.modules.nixos.dracaena =
    { config, ... }:
    {
      services.paseo = {
        user = "snowflake";
        hostnames = [ config.tailnet.dracaena ];
        settings.features.webUi.enabled = true;
      };

      services.tailscale.serve.services.paseo.endpoints =
        let
          port = toString config.services.paseo.port;
        in
        {
          "https:${port}" = "http://127.0.0.1:${port}";
        };
    };

  # Paseo's orchestration skills (what the UI's "Install" would copy), from the
  # source of the packaged Paseo so they match the daemon. Skills are global to
  # the user, so only here, where agents only ever run through Paseo.
  flake.modules.homeManager.dracaena =
    { pkgs, ... }:
    {
      skills.sources.paseo = "${pkgs.paseo.src}/skills";
    };
}
