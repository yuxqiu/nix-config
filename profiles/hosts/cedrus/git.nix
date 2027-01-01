{
  # Commits here are the owner's.
  flake.modules.homeManager.cedrus =
    { config, ... }:
    {
      programs.git = {
        settings.user = {
          inherit (config.identity) name email;
        };
        signing.key = config.identity.keys."github-sign";
      };
    };
}
