{
  flake.modules.homeManager.ssh =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      # Only known hosts are kept. ~/.ssh itself is not: a config or a file
      # in config.d left there by any program running as the user would make
      # every later ssh run its commands (ProxyCommand, Match exec), so they
      # last only until the next reboot. Keys come from the agent.
      persistence.directories = [
        {
          directory = ".local/state/ssh";
          mode = "0700";
        }
      ];
      programs.ssh = {
        enable = true;

        settings = lib.mapAttrs (_: hostName: { HostName = hostName; }) config.tailnet // {
          # base config
          "*" = {
            # ssh_config(5) defaults, written out: the agent is never
            # forwarded to a host, and used keys aren't added to it.
            forwardAgent = false;
            addKeysToAgent = "no";
            # Probe an idle server every 5 min (owner's choice; ssh_config(5)
            # default: off). With the default ServerAliveCountMax of 3 a dead
            # connection is dropped after about 15 min instead of hanging.
            serverAliveInterval = 300;
            hashKnownHosts = true;
            userKnownHostsFile = "~/.local/state/ssh/known_hosts";
          };
        };

        includes = [ "config.d/*" ];
        enableDefaultConfig = false;
      };

      # ssh for slow links: mosh shows typed characters before the server
      # echoes them. The server needs mosh-server (modules/services/sshd.nix).
      home.packages = [ pkgs.mosh ];
      programs.zsh.shellAliases.sshx = "mosh";
    };
}
