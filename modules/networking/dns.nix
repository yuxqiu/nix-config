{
  flake.modules.nixos.dns =
    { pkgs, ... }:
    let
      dnscrypt-resolvers = pkgs.fetchFromGitHub {
        owner = "DNSCrypt";
        repo = "dnscrypt-resolvers";
        rev = "bea0062cbd744b26ab585a89458fbe8de27a6fbd"; # follow:branch master
        hash = "sha256-TjQtwlyOfPhDgOj4A3UETBM2WpnZxGYdy4IuX3KOQGc=";
      };
      # Key the dnscrypt-resolvers lists are signed with (published in that
      # repo's README).
      resolversMinisignKey = "RWQf6LRCGA9i53mlYecO4IzT51TGPpvWucNSCh1CBM0QTaLn73Y7GFO3";
    in
    {
      config = {
        services.resolved.enable = true;

        services.dnscrypt-proxy = {
          enable = true;
          settings = {
            listen_addresses = [ "127.0.0.1:53" ];

            sources.public-resolvers = {
              cache_file = "${dnscrypt-resolvers}/v3/public-resolvers.md";
              minisign_key = resolversMinisignKey;
            };

            sources.relays = {
              cache_file = "${dnscrypt-resolvers}/v3/relays.md";
              minisign_key = resolversMinisignKey;
            };

            sources.odoh-servers = {
              cache_file = "${dnscrypt-resolvers}/v3/odoh-servers.md";
              minisign_key = resolversMinisignKey;
            };

            sources.odoh-relays = {
              cache_file = "${dnscrypt-resolvers}/v3/odoh-relays.md";
              minisign_key = resolversMinisignKey;
            };

            server_names = [
              "odoh-cloudflare"
              "odoh-snowstorm"
              # Fallbacks when the ODoH servers are unreachable
              "controld-unfiltered"
              "mullvad-doh"
            ];

            # This creates the [anonymized_dns] section in dnscrypt-proxy.toml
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
    };
}
