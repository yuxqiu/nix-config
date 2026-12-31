{ config, ... }:
let
  nixosXray = config.flake.modules.nixos.xray;
in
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
                    # adds them on the TUN link once, at start; they stay
                    # when the physical link drops and comes back.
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

          # While `proxy` is active, only Xray sends to the internet over a
          # physical link. The routes alone do not ensure that: they vanish
          # with Xray, a more specific route (e.g. from DHCP) wins over them,
          # and a socket bound to the physical interface ignores them.
          # Loading it replaces the whole table in one transaction.
          onlyXrayEgress = pkgs.writeText "only-xray-egress.nft" ''
            table inet only_xray_egress
            delete table inet only_xray_egress
            table inet only_xray_egress {
              chain output {
                type filter hook output priority filter; policy accept;
                # What enters the tailnet link leaves again as tailscaled's
                # own packets, which are checked here too.
                oifname { "lo", "${tun.interface}", "${config.services.tailscale.interfaceName}" } accept

                # The connection is marked because `skuid` matches only while
                # the socket is open: data still queued when Xray closes it is
                # sent without an owner. 1 is an arbitrary non-zero mark.
                meta skuid "xray" ct mark set 1 accept
                ct mark 1 accept

                # A DHCP lease is renewed at the server's own address, which
                # can be public (RFC 2131 sections 4.1 and 4.4.5).
                udp sport 68 udp dport 67 accept
                # Neighbor discovery uses hop limit 255 (RFC 4861 section 7.1)
                # and also addresses neighbors by their public addresses.
                ip6 hoplimit 255 icmpv6 type { nd-neighbor-solicit, nd-neighbor-advert } accept

                # DNS and DNS over TLS/QUIC, before the LAN is accepted: the
                # DNS server DHCP brings is usually on it.
                meta l4proto { tcp, udp } th dport { 53, 853 } reject with icmpx admin-prohibited

                # Risk accepted: LAN devices are reached directly. Private-Use,
                # link-local, multicast and limited broadcast (IANA
                # Special-Purpose Address Registries, RFC 5771, RFC 4291).
                ip daddr { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16, 224.0.0.0/4, 255.255.255.255 } accept
                ip6 daddr { fc00::/7, fe80::/10, ff00::/8 } accept

                reject with icmpx admin-prohibited
              }
            }
          '';
          loadOnlyXrayEgress = "${lib.getExe pkgs.nftables} -f ${onlyXrayEgress}";
        in
        {
          imports = [ nixosXray ];

          # Its own unit, so the rules stay when Xray stops or crashes. Leaving
          # `proxy` stops it, which removes them.
          systemd.services.only-xray-egress = {
            description = "Let only Xray reach the internet over physical links";
            wantedBy = [ "multi-user.target" ];
            wants = [ "network-pre.target" ];
            before = [
              "network-pre.target"
              "xray.service"
            ];
            # A changed ruleset replaces the old one without a gap.
            reloadIfChanged = true;
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              ExecStart = loadOnlyXrayEgress;
              ExecReload = loadOnlyXrayEgress;
              ExecStop = "${lib.getExe pkgs.nftables} delete table inet only_xray_egress";
            };
          };

          # DynamicUser= takes a static user of the unit's name if there is one
          # (systemd.exec(5)). The egress rules need it: nft looks the name up
          # when it loads them, before Xray runs.
          users.users.xray = {
            isSystemUser = true;
            group = "xray";
          };
          users.groups.xray = { };

          systemd.services.xray = {
            after = [ "network-online.target" ];
            wants = [ "network-online.target" ];
            # autoSystemDnsToGateway runs `resolvectl` from PATH.
            path = [ config.systemd.package ];
            unitConfig.ConditionPathExists = config.sops.secrets."xray.json".path;
            serviceConfig = {
              ExecStart = lib.mkForce "${xray}/bin/xray run -config \"\${CREDENTIALS_DIRECTORY}\"/config.json -config ${tunConfig}";
              Restart = "on-failure";
              # 5 restarts 5 s apart take 25 s, past systemd's default start
              # limit (5 starts in 10 s, DefaultStartLimitBurst and
              # DefaultStartLimitIntervalSec), so it is retried for as long as
              # it fails.
              RestartSec = "5";
            };
          };

          # resolved admits only root and its own user without asking polkit
          # (systemd src/shared/bus-polkit.c, bus_verify_polkit_async_full),
          # and Xray runs as the user `xray`. Accepted risk: a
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
