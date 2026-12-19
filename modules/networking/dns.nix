{
  flake.modules.nixos.dns =
    { lib, pkgs, ... }:
    let
      dnscrypt-resolvers = pkgs.fetchFromGitHub {
        owner = "DNSCrypt";
        repo = "dnscrypt-resolvers";
        rev = "e1fe953ffa6f116c5cfb28e4844c2843d9b7dde2"; # follow:branch master
        hash = "sha256-wF9RYm+HPFpf5s0jNGjyPsyJ6dapJRXEQ1LnrWpAFM0=";
      };
      # Key the dnscrypt-resolvers lists are signed with (published in that
      # repo's README).
      resolversMinisignKey = "RWQf6LRCGA9i53mlYecO4IzT51TGPpvWucNSCh1CBM0QTaLn73Y7GFO3";
    in
    {
      services.resolved.enable = true;

      services.dnscrypt-proxy = {
        enable = true;
        settings = {
          listen_addresses = [ "127.0.0.1:53" ];

          sources =
            lib.genAttrs
              [
                "public-resolvers"
                "relays"
                "odoh-servers"
                "odoh-relays"
              ]
              (list: {
                cache_file = "${dnscrypt-resolvers}/v3/${list}.md";
                minisign_key = resolversMinisignKey;
              });

          # Every query goes to one of these, chosen by the default load
          # balancing (`wp2`): of two random servers, the one with the better
          # measured latency. The direct DoH servers answer faster than the
          # ODoH servers through their relay, so they take most queries.
          # Risk accepted: those queries skip the relay, so ControlD and Quad9
          # see this machine's address with the names it looks up.
          server_names = [
            "odoh-cloudflare"
            "odoh-snowstorm"
            "controld-unfiltered"
            "quad9-doh-ip4-port443-nofilter-pri"
          ];

          anonymized_dns = {
            skip_incompatible = true;
            routes = [
              {
                server_name = "odoh-snowstorm";
                via = [ "odohrelay-crypto-sx" ];
              }
              {
                server_name = "odoh-cloudflare";
                via = [ "odohrelay-crypto-sx" ];
              }
            ];
          };

          require_dnssec = true;
          require_nolog = true;
          require_nofilter = true;
          odoh_servers = true;
          dnscrypt_servers = true;
        };
      };

      services.resolved.settings.Resolve = {
        DNS = "127.0.0.1";
        FallbackDNS = "";
        # Routes every domain to the global server, ahead of DNS servers
        # that links (e.g. DHCP) bring.
        Domains = [ "~." ];
      };
    };
}
