{
  flake.modules.homeManager.jj =
    { config, ... }:
    let
      inherit (config.programs) git;
    in
    {
      programs.jujutsu = {
        enable = true;
        settings = {
          # The host's git identity.
          user = {
            inherit (git.settings.user) name email;
          };
          signing = {
            behavior = "own";
            backend = "ssh";
            key = git.signing.key;
          };
        };
      };
    };
}
