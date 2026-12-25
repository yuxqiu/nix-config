{
  flake.modules.nixos.ficus = {
    # The Pi has no battery-backed clock, so it boots at systemd's build
    # date (or the last saved time) and TLS refuses certificates issued
    # since: Tailscale and the DoH-only DNS (nixos.dns) fail until the clock
    # is set. NTP servers given as host names need that DNS first, so
    # timesyncd uses Cloudflare's addresses: anycast, no lookup
    # (developers.cloudflare.com/time-services/ntp/usage). Cloudflare sees
    # ficus's NTP requests (docs/DECISIONS.md).
    networking.timeServers = [
      "162.159.200.1"
      "162.159.200.123"
      "2606:4700:f1::1"
      "2606:4700:f1::123"
    ];
  };
}
