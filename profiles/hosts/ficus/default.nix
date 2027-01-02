{
  config,
  ...
}:

{
  configurations.nixos = {
    "ficus" = {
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
        config.flake.modules.nixos.nm
        config.flake.modules.nixos.tailscale

        # security
        config.flake.modules.nixos.hardening
        config.flake.modules.nixos.coredump
        # Wipes / at every boot; only the paths listed in `persistence` are kept.
        config.flake.modules.nixos.persistence

        # services
        config.flake.modules.nixos.journald
        config.flake.modules.nixos.sshd

        # host
        config.flake.modules.nixos.ficus
      ];
      # No login user: root over SSH only, like dracaena's deploys.
    };
  };
}
