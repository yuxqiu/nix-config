{
  # No stored GitHub credentials for the agent user: work leaves this box via
  # cedrus (a git remote over the tailnet), or with an SSH key the owner loads
  # into the agent (pass-ssh.nix).
  #
  # Agents here commit as the owner's bot account on GitHub, not as the owner,
  # and sign with its key. Until pass-ssh has loaded that key, a commit fails.
  flake.modules.homeManager.dracaena =
    { config, ... }:
    {
      programs.git = {
        settings.user = {
          name = "yuxqiu-bot";
          email = "yuxqiu+bot@proton.me";
        };
        signing.key = config.identity.keys."github-bot-sign";
      };
    };
}
