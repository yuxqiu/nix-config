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
        config.flake.modules.nixos.ephemeral-root

        # cli
        config.flake.modules.nixos.pass-ssh

        # services
        config.flake.modules.nixos.journald
        config.flake.modules.nixos.sshd

        # dev
        config.flake.modules.nixos.paseo

        # user
        config.flake.modules.nixos.snowflake
        config.flake.modules.nixos.dracaena
      ];
      homeManager.username = "snowflake";
      homeManager.stateVersion = "27.05";
      homeManager.modules = [
        # base
        config.flake.modules.homeManager.base

        # cli
        config.flake.modules.homeManager.git
        config.flake.modules.homeManager.openssh-agent

        # dev (ai)
        config.flake.modules.homeManager.agents
        config.flake.modules.homeManager.rex

        # user
        config.flake.modules.homeManager.dracaena
      ];
    };
  };
}
