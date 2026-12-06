{
  flake.modules.nixos.tailscale =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.services.tailscale.serve;

      serveServiceType = lib.types.submodule {
        options = {
          endpoints = lib.mkOption {
            type = lib.types.attrsOf lib.types.str;
            description = ''
              Map of incoming traffic patterns to local targets.

              Keys should be in the format `<protocol>:<port>`.
              Supported protocols: https, http, tcp.

              Values should be in the format `<protocol>://<host>:<port>`.
            '';
            example = lib.literalExpression ''
              {
                "https:4433" = "http://127.0.0.1:4433";
                "tcp:6767" = "tcp://127.0.0.1:6767";
              }
            '';
          };
        };
      };

      serveCommands =
        let
          mkCmd =
            name: serviceCfg:
            lib.concatMapAttrsStringSep "\n" (
              listener: target:
              let
                match = builtins.match "(https|http|tcp):([0-9]+)" listener;
                parts =
                  if match == null then
                    throw "tailscale serve: endpoint key `${listener}` of `${name}` must be `<https|http|tcp>:<port>`"
                  else
                    match;
                proto = builtins.elemAt parts 0;
                port = builtins.elemAt parts 1;
              in
              "tailscale serve --bg --${proto} ${port} ${target}"
            ) serviceCfg.endpoints;
        in
        lib.concatStringsSep "\n" (lib.mapAttrsToList mkCmd cfg.services);

      # `tailscale serve` keys its config by listener alone, not by service
      # name, so a listener given in two services ends with the later one.
      listenerServices = lib.zipAttrs (
        lib.mapAttrsToList (
          name: serviceCfg: lib.mapAttrs (_listener: _target: name) serviceCfg.endpoints
        ) cfg.services
      );
      sharedListeners = lib.filterAttrs (_listener: names: lib.length names > 1) listenerServices;
    in
    {
      # NOTE: upstream only configures Tailscale Services (svc:, `serve set-config`),
      # which requires a tagged host and admin-console service definitions. This
      # module does node-level serve on the machine's own MagicDNS name instead.
      disabledModules = [ "services/networking/tailscale-serve.nix" ];

      options.services.tailscale.serve = {
        enable = lib.mkEnableOption "Tailscale Serve configuration";

        services = lib.mkOption {
          type = lib.types.attrsOf serveServiceType;
          default = { };
          description = ''
            Services to configure for Tailscale Serve.

            Each attribute name is the service's name.
          '';
          example = lib.literalExpression ''
            {
              nogon = {
                endpoints = {
                  "https:4433" = "http://127.0.0.1:4433";
                };
              };
            }
          '';
        };
      };

      config = {
        assertions = [
          {
            assertion = sharedListeners == { };
            message = "services.tailscale.serve: each listener may appear in one service only; shared: ${
              lib.concatStringsSep ", " (
                lib.mapAttrsToList (
                  listener: names: "${listener} (${lib.concatStringsSep ", " names})"
                ) sharedListeners
              )
            }";
          }
        ];
        persistence.directories = [
          # tailscaled.service's StateDirectoryMode= sets the mode at every
          # start.
          {
            directory = "/var/lib/tailscale";
            mode = config.persistence.programSetsMode;
          }
        ];
        services.tailscale = {
          enable = true;
          authKeyFile = config.sops.secrets."tailscale_key".path;
          disableUpstreamLogging = true;
        };
        sops.secrets."tailscale_key" = {
          mode = "0400";
          owner = config.users.users.root.name;
          restartUnits = [ "tailscaled.service" ];
        };

        # tailscaled-autoconnect (the upstream module's, there because
        # authKeyFile is set) is Type=notify and reports ready once the node
        # is Running, so ordering after it replaces polling tailscaled here.
        # Its start gives up after systemd's DefaultTimeoutStartSec (90 s),
        # e.g. on an offline boot. Wants=, not Requires=: with Requires= a
        # failed autoconnect leaves this unit unstarted rather than failed
        # (systemd.unit(5)), and Restart= acts only on a failed run
        # (systemd.service(5)). With Wants= the script's state check fails
        # instead, and each restart queues a start job that pulls
        # autoconnect in again, so serve is set up once the tailnet is up.
        systemd.services.tailscale-serve = lib.mkIf cfg.enable {
          description = "Tailscale serve proxy service";
          # Started with autoconnect, not by multi-user.target: a target is
          # ordered after the units it wants (systemd.target(5)), so boot
          # would wait for this oneshot, up to autoconnect's 90 s offline.
          wantedBy = [ "tailscaled-autoconnect.service" ];
          after = [ "tailscaled-autoconnect.service" ];
          wants = [ "tailscaled-autoconnect.service" ];
          partOf = [ "tailscaled.service" ];
          # Retry for as long as it takes to come online.
          startLimitIntervalSec = 0;
          path = [
            config.services.tailscale.package
            pkgs.jq
          ];
          enableStrictShellChecks = true;
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            Restart = "on-failure";
            # The owner's choice of how soon after the tailnet comes up
            # served sites are reachable; no upstream value.
            RestartSec = "30s";
            ExecStop = "${lib.getExe config.services.tailscale.package} serve reset";
          };
          script = ''
            state="$(tailscale status --json --peers=false | jq -r .BackendState)"
            if [ "$state" != Running ]; then
              echo "tailscale-serve: Tailscale is $state, not Running" >&2
              exit 1
            fi
            ${serveCommands}
          '';
        };
      };
    };
}
