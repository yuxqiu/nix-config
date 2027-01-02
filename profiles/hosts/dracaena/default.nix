{
  config,
  ...
}:

{
  configurations.nixos = {
    "dracaena" = {
      system = "aarch64-linux";
      stateVersion = "27.05";
      modules = [
        # base
        config.flake.modules.nixos.base

        # hardware
        config.flake.modules.nixos.disko

        # networking
        config.flake.modules.nixos.dns
        config.flake.modules.nixos.firewall
        config.flake.modules.nixos.tailscale
        config.flake.modules.nixos.xray

        # security
        config.flake.modules.nixos.hardening
        config.flake.modules.nixos.coredump
        # Wipes / at every boot; only the paths listed in `persistence` are kept.
        config.flake.modules.nixos.persistence

        # cli
        config.flake.modules.nixos.pass-ssh

        # services
        config.flake.modules.nixos.journald
        config.flake.modules.nixos.sshd

        # dev
        config.flake.modules.nixos.paseo

        # user
        config.flake.modules.nixos.bot
        config.flake.modules.nixos.dracaena
      ];
      homeManager.users.bot = {
        stateVersion = "27.05";
        modules = [
          # base
          config.flake.modules.homeManager.base

          # cli
          config.flake.modules.homeManager.gh
          config.flake.modules.homeManager.git
          config.flake.modules.homeManager.openssh-agent

          # dev (ai)
          config.flake.modules.homeManager.agents
          config.flake.modules.homeManager.rex

          # nix: agents update this repo from here
          config.flake.modules.homeManager.nix
          config.flake.modules.homeManager.nix-update
          config.flake.modules.homeManager.os

          # user
          config.flake.modules.homeManager.dracaena
        ];
      };
    };
  };
}
