{ inputs, ... }:
{
  # Rex terminal server for the account, reachable from other devices on the
  # tailnet (such as the Rex phone app) at
  # http://<host>.<tailnet>.ts.net:7297. The server is a user service, so it
  # runs only while the user is logged in, unless the host turns on
  # lingering for the user.
  flake.modules.homeManager.rex = {
    imports = [ inputs.rex.homeManagerModules.default ];

    # The server's host ID, machine owner and saved sessions
    # (servers/<id>/snapshot), which it restores when it starts.
    persistence.directories = [
      {
        directory = ".local/state/rex";
        mode = "0700";
      }
    ];

    services.rex = {
      enable = true;
      # Plain HTTP on the host's tailnet addresses, encrypted by WireGuard.
      # Rex asks the host's tailscaled who each caller is and admits only
      # the node's owner. tailscaled's ts-input chain accepts all traffic on
      # tailscale0 ahead of the NixOS firewall, so no port is opened here.
      # 7297 is Rex's default port: a client given a bare hostname tries it.
      extraListen = [ "tailnet://:7297" ];
      # Git config for everything run in Rex terminals, layered over the
      # user's own via GIT_CONFIG_* (highest precedence short of `-c`).
      # Commits made there, often by agents, are left unsigned for the user
      # to re-sign on review.
      environment = {
        GIT_CONFIG_COUNT = "2";
        GIT_CONFIG_KEY_0 = "commit.gpgSign";
        GIT_CONFIG_VALUE_0 = "false";
        GIT_CONFIG_KEY_1 = "tag.gpgSign";
        GIT_CONFIG_VALUE_1 = "false";
      };
    };
  };
}
