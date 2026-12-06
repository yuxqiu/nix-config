{
  flake.modules.homeManager.docker =
    { pkgs, ... }:
    {
      persistence.directories = [
        {
          directory = ".local/share/docker";
          mode = "0710";
        }
      ];
      home.packages = with pkgs; [ lazydocker ];

      programs.zsh = {
        shellAliases = {
          dockps = ''docker ps --format "{{.ID}} {{.Names}}"'';
          docklsc = "docker ps -a";
          dockrmc = "docker rm";
          docklsi = "docker images -a";
          dockrmi = "docker rmi";
        };

        siteFunctions = {
          docksh = ''
            docker exec -it "$1" /bin/bash
          '';
        };
      };
    };

  # Rootless: membership in the docker group of a root daemon is root-equivalent.
  flake.modules.nixos.docker =
    { lib, modulesPath, ... }:
    let
      upstreamUnit = builtins.readFile "${modulesPath}/virtualisation/docker-rootless.nix";
    in
    {
      virtualisation.docker.rootless = {
        enable = true;
        setSocketVariable = true;
      };
      # The user unit is wanted by every user manager and nixpkgs only
      # excludes root; this keeps it from starting (and failing) in system
      # users' managers, such as the greeter's.
      systemd.user.services.docker.unitConfig.ConditionUser = lib.mkForce "!@system";
      warnings = lib.optional (!lib.hasInfix ''ConditionUser = "!root";'' upstreamUnit) ''
        modules/virtualization/docker.nix: nixpkgs' docker-rootless.nix no longer sets ConditionUser = "!root" on the docker user unit. If it now keeps the unit out of system users' managers, remove the ConditionUser override and this warning; otherwise update this check to upstream's new value.
      '';
    };
}
