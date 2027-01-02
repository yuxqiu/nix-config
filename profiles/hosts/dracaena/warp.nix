{
  flake.modules.nixos.dracaena =
    { pkgs, ... }:
    let
      # WARP's local SOCKS5 proxy port. Xray's outbound to WARP names the
      # same port in the `xray.json` secret (secrets/dracaena.yaml), which
      # Nix cannot generate: change both together.
      proxyPort = 40000;
    in
    {
      # The device registration made by warp-setup below.
      persistence.directories = [ "/var/lib/cloudflare-warp" ];
      services.cloudflare-warp = {
        enable = true;
        # WARP only connects out; the module opens its UDP port by default.
        openFirewall = false;
      };

      # warp-svc only starts the daemon; registration + proxy mode are
      # `warp-cli` calls against it, not declarative options this module
      # exposes. Each step is idempotent, so this runs on every boot.
      systemd.services.warp-setup = {
        description = "Cloudflare WARP registration and proxy mode";
        after = [ "cloudflare-warp.service" ];
        requires = [ "cloudflare-warp.service" ];
        wantedBy = [ "multi-user.target" ];
        path = [ pkgs.cloudflare-warp ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          # warp-svc (Type=simple) signals no readiness, so the script polls
          # it. A oneshot has no start timeout by default; this is systemd's
          # DefaultTimeoutStartSec (systemd-system.conf), after which the
          # unit fails.
          TimeoutStartSec = 90;
        };
        script = ''
          set -euo pipefail
          # 1 s between checks; the bound is TimeoutStartSec.
          until warp-cli --accept-tos status; do
            sleep 1
          done
          warp-cli --accept-tos registration show || warp-cli --accept-tos registration new
          warp-cli --accept-tos mode proxy
          warp-cli --accept-tos proxy port ${toString proxyPort}
          warp-cli --accept-tos connect
        '';
      };
    };
}
