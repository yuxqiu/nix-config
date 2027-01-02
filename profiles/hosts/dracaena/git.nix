{
  # Risk accepted: gh is logged in as the bot account (gh.nix keeps the login), so
  # every process of this user can write to each repository the bot can reach, also
  # before any SSH key is loaded (THREAT_MODEL). Git itself uses SSH: an SSH key the
  # owner loads into the agent (pass-ssh.nix), or cedrus over the tailnet.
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

      # ~/.ssh/known_hosts is on the tmpfs root. Without this entry the first
      # connection to GitHub after a reboot asks a question that no agent run can
      # answer. ssh reads known_hosts2 too by default (ssh_config(5),
      # UserKnownHostsFile), and the first file stays writable for other hosts.
      # Source: `ssh_keys` in https://api.github.com/meta.
      home.file.".ssh/known_hosts2".text = ''
        github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl
      '';
    };
}
