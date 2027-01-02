{
  # Commits here are the owner's.
  flake.modules.homeManager.cedrus =
    { config, ... }:
    {
      programs.git = {
        settings.user = {
          name = "yuxqiu";
          email = "yuxqiu@proton.me";
        };
        signing.key = config.identity.keys."github-sign";
      };
    };
}
