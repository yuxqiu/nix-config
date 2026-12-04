{
  flake.modules.nixos.cedrus =
    { lib, ... }:
    {
      # The Xray client exists only in the `proxy` specialisation: being in it
      # means all traffic goes through the proxy. Enter and leave it with
      # `os-spec proxy` / `os-spec base`; a reboot comes back without it.
      specialisation.proxy.configuration =
        { pkgs, config, ... }:
        let
          xray = config.services.xray.package;

          # 198.18.0.0/15 is the RFC 2544 benchmarking range: never routed on
          # the internet and outside Docker's default address pools. The
          # fake-IP pool takes the lower /16, the TUN link a /30 in the upper
          # /16. Xray hands the system resolver the gateway address plus one
          # (198.19.0.2), which the TUN answers (Xray proxy/tun/README.md,
          # "SYSTEM DNS ON LINUX").
          tun = {
            interface = "xray0";
            fakeIpPool = "198.18.0.0/16";
            gateway = "198.19.0.1/30";
          };

          # Merged after the sops config. Xray's multi-file rules: inbounds and
          # outbounds merge by tag, but a later file's `dns` and `routing`
          # replace the earlier ones whole, so those stay in the sops config:
          # `fakedns` first in `dns.servers`, and a first routing rule sending
          # `inboundTag = [ "tun" ]`, `port = 53` to `dns-out`. The file name
          # must contain "tail" so `dns-out` is appended instead of becoming
          # the default outbound.
          tunConfig = pkgs.writeTextFile {
            name = "xray-tun-tail.json";
            text = builtins.toJSON {
              # FakeDNS keeps a domain's fake IP until `poolSize` newer domains
              # evict it (LRU), not for a fixed time. 65535 fits in the /16.
              fakedns = [
                {
                  ipPool = tun.fakeIpPool;
                  poolSize = 65535;
                }
              ];
              inbounds = [
                {
                  tag = "tun";
                  protocol = "tun";
                  settings = {
                    name = tun.interface;
                    gateway = [ tun.gateway ];
                    # Halves of each address family: more specific than any
                    # default route, so they win without touching it. Xray
                    # adds them on the TUN link and re-adds them when the
                    # routing table changes.
                    autoSystemRoutingTable = [
                      "0.0.0.0/1"
                      "128.0.0.0/1"
                      "::/1"
                      "8000::/1"
                    ];
                    # Binds outbounds to the physical interface so Xray's own
                    # traffic skips the TUN routes.
                    autoOutboundsInterface = "auto";
                    # Runs `resolvectl dns/domain ~./default-route` on the TUN
                    # link at start and `resolvectl revert` at stop.
                    autoSystemDnsToGateway = true;
                  };
                  # Maps a fake IP back to its domain; without it the
                  # outbound receives the fake IP as the destination.
                  sniffing = {
                    enabled = true;
                    destOverride = [ "fakedns" ];
                  };
                }
              ];
              outbounds = [
                {
                  tag = "dns-out";
                  protocol = "dns";
                }
              ];
            };
            checkPhase = ''
              ${xray}/bin/xray run -test -c $out
            '';
          };
        in
        {
          sops.secrets."xray.json" = {
            restartUnits = [ "xray.service" ];
          };

          services.xray = {
            enable = true;
            settingsFile = config.sops.secrets."xray.json".path;
          };

          systemd.services.xray = {
            after = [ "network-online.target" ];
            wants = [ "network-online.target" ];
            # autoSystemDnsToGateway runs `resolvectl` from PATH.
            path = [ config.systemd.package ];
            unitConfig.ConditionPathExists = config.sops.secrets."xray.json".path;
            serviceConfig.ExecStart = lib.mkForce "${xray}/bin/xray run -config \"\${CREDENTIALS_DIRECTORY}\"/config.json -config ${tunConfig}";
          };

          # resolved admits only root and its own user without asking polkit
          # (systemd src/shared/bus-polkit.c, bus_verify_polkit_async_full),
          # and xray runs as the DynamicUser `xray`. Accepted risk: a
          # compromised Xray can point the TUN link's DNS anywhere, which it
          # can already do by answering every query itself.
          security.polkit.extraConfig = ''
            polkit.addRule(function(action, subject) {
              if (subject.user == "xray" &&
                  action.lookup("interface") == "${tun.interface}" &&
                  [ "org.freedesktop.resolve1.set-dns-servers",
                    "org.freedesktop.resolve1.set-domains",
                    "org.freedesktop.resolve1.set-default-route",
                    "org.freedesktop.resolve1.revert" ].indexOf(action.id) >= 0) {
                return polkit.Result.YES;
              }
            });
          '';

          # The global `Domains=~.` (dns.nix) would tie with the TUN link's
          # `~.`, and resolved would query both, sending lookups past Xray.
          services.resolved.settings.Resolve.Domains = lib.mkForce [ ];

          networking.firewall.trustedInterfaces = [ tun.interface ];
          networking.firewall.checkReversePath = "loose";
        };
    };
}
