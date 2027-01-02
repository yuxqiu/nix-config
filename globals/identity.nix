{ lib, ... }:
{
  # The public keys of the person who owns this flake and of their bot account,
  # available in every NixOS and Home Manager config through `generic.base`.
  # Login accounts and git authors are set per host.
  flake.modules.generic.base = {
    options.identity.keys = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      description = "Public SSH keys, by their name in Proton Pass";
    };

    config.identity.keys = {
      "general-ssh" =
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGtp1+EuAzwj3dfP6onSJDk/3arY6W6bgMyPC3BFk1bK yuxqiu+general-ssh@proton.me";
      "github-login" =
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKBtmfn31tMjRZZdYzFXoiv3MKVbbq4cj7nvucqvHOIJ yuxqiu+github-login@proton.me";
      "github-sign" =
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICf3yzISfsyM4+PCoz0LSGL+i9aECon/xvIF2YX5Dl3u yuxqiu+github-sign@proton.me";
      # The bot account's (profiles/hosts/dracaena/git.nix).
      "github-bot-login" =
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIC/x5ERJbpgjN3tVnCO4NjaOhRYXYgRcJDJPAuTz0T5Z yuxqiu+bot@proton.me";
      "github-bot-sign" =
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKd6UTB6iug+WmfHfIm7OMIdln3zYBA+n1CH+qiyadCs yuxqiu+bot@proton.me";
    };
  };
}
