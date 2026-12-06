{
  flake.modules.nixos.localsend =
    { config, pkgs, ... }:
    let
      # localsend-port open|close|status: opens or closes LocalSend's port in the
      # NixOS iptables firewall for IPv4 and IPv6, for while a transfer is expected.
      # The rules sit in the nixos-fw chain and last until a reboot or a firewall
      # reload (firewall.service restarting, e.g. on a switch that changes it),
      # which rebuilds the chain without them.
      localsend-port = pkgs.writeShellApplication {
        name = "localsend-port";
        # the iptables whose nixos-fw chain the firewall loaded
        runtimeInputs = [ config.networking.firewall.package ];
        text = ''
          # LocalSend's default port, TCP for transfers and UDP for multicast
          # discovery; nixpkgs' programs.localsend opens the same one (firewallPort
          # in nixos/modules/programs/localsend.nix).
          readonly PORT=53317

          usage() {
            echo "usage: localsend-port open|close|status"
          }

          if [[ $# -ne 1 ]]; then
            usage >&2
            exit 2
          fi
          case "$1" in
            open | close | status) ;;
            -h | --help)
              usage
              exit 0
              ;;
            *)
              usage >&2
              exit 2
              ;;
          esac

          if [[ $EUID -ne 0 ]]; then
            exec sudo "$0" "$@"
          fi

          for tool in iptables ip6tables; do
            # Fails loudly when the NixOS firewall isn't loaded.
            "$tool" -w -n -L nixos-fw > /dev/null
            for proto in tcp udp; do
              rule=(nixos-fw -p "$proto" --dport "$PORT" -j nixos-fw-accept)
              case "$1" in
                open)
                  if ! "$tool" -w -C "''${rule[@]}" 2> /dev/null; then
                    "$tool" -w -I "''${rule[@]}"
                  fi
                  ;;
                close)
                  while "$tool" -w -C "''${rule[@]}" 2> /dev/null; do
                    "$tool" -w -D "''${rule[@]}"
                  done
                  ;;
              esac
              if "$tool" -w -C "''${rule[@]}" 2> /dev/null; then
                state=open
              else
                state=closed
              fi
              echo "$tool $proto/$PORT: $state"
            done
          done
        '';
      };
    in
    {
      programs.localsend = {
        enable = true;
        # Closed by default; `localsend-port open` opens it until the next
        # reboot or firewall reload.
        openFirewall = false;
      };

      environment.systemPackages = [ localsend-port ];

      assertions = [
        {
          # localsend-port edits the iptables backend's nixos-fw chain.
          assertion = config.networking.firewall.backend == "iptables";
          message = "localsend.nix: localsend-port only supports the iptables firewall backend, not ${config.networking.firewall.backend}.";
        }
      ];
    };
}
