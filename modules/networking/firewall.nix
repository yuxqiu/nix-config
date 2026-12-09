{
  flake.modules.nixos.firewall =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.networking.firewall;

      # Every iptables rule one entry opens, as argument lists after the chain
      # name: one per interface (none: all of them), protocol and port.
      entryRules =
        name: entry:
        let
          protoPorts =
            map (port: [
              "tcp"
              port
            ]) entry.tcp
            ++ map (port: [
              "udp"
              port
            ]) entry.udp;
          interfaceArgs =
            if entry.interfaces == [ ] then
              [ [ ] ]
            else
              map (i: [
                "-i"
                i
              ]) entry.interfaces;
        in
        lib.concatMap (
          interface:
          map (
            protoPort:
            interface
            ++ [
              "-p"
              (builtins.elemAt protoPort 0)
              "--dport"
              (toString (builtins.elemAt protoPort 1))
              "-m"
              "comment"
              "--comment"
              "on-demand:${name}"
            ]
          ) protoPorts
        ) interfaceArgs;

      # What completion shows next to an entry's name, e.g. "tcp 7236 on p2p-+".
      entrySummary =
        entry:
        lib.concatStringsSep ", " (
          lib.optional (entry.tcp != [ ]) "tcp ${lib.concatMapStringsSep " " toString entry.tcp}"
          ++ lib.optional (entry.udp != [ ]) "udp ${lib.concatMapStringsSep " " toString entry.udp}"
        )
        + lib.optionalString (entry.interfaces != [ ]) " on ${lib.concatStringsSep " " entry.interfaces}";

      # firewall-port [<name>|all open|close|status] (no arguments: all status):
      # opens or closes the ports an onDemandPorts entry declares, in the NixOS
      # iptables firewall for IPv4 and IPv6. Each rule carries the comment
      # on-demand:<name>, and close deletes every rule with that comment, so
      # rules from an older declaration of the entry go too. The rules sit in
      # the nixos-fw chain and last until a reboot or a firewall reload
      # (firewall.service restarting, e.g. on a switch that changes it), which
      # rebuilds the chain without them.
      #
      # Shell completion: `firewall-port __complete WORD...` prints the
      # candidates for the last WORD, and the zsh and bash completions below
      # only hand them to the shell.
      zshCompletion = pkgs.writeText "_firewall-port" ''
        #compdef firewall-port
        local -a lines candidates
        local line
        lines=("''${(@f)$(firewall-port __complete "''${(@)words[2,CURRENT]}" 2>/dev/null)}")
        for line in $lines; do
          [[ -n $line ]] || continue
          # _describe reads value:description; a colon in the value is escaped.
          candidates+=("''${''${line%%$'\t'*}//:/\\:}:''${line#*$'\t'}")
        done
        (( $#candidates )) && _describe -t firewall-port firewall-port candidates
      '';

      bashCompletion = pkgs.writeText "firewall-port.bash" ''
        _firewall_port() {
          local cur=''${COMP_WORDS[COMP_CWORD]} out
          out=$(firewall-port __complete "''${COMP_WORDS[@]:1:COMP_CWORD}" 2>/dev/null) || return
          mapfile -t COMPREPLY < <(compgen -W "$(cut -f1 <<<"$out")" -- "$cur")
        }
        complete -F _firewall_port firewall-port
      '';

      firewall-port =
        (pkgs.writeShellApplication {
          name = "firewall-port";
          # the iptables whose nixos-fw chain the firewall loaded
          runtimeInputs = [
            cfg.package
            pkgs.gawk
          ];
          text = ''
            readonly ENTRIES=(${lib.escapeShellArgs (lib.attrNames cfg.onDemandPorts)})

            usage() {
              echo "usage: firewall-port [<name>|all open|close|status]"
              echo "entries: ''${ENTRIES[*]}"
            }

            # for_each_rule <function> <name>: calls <function> with each of the
            # entry's rules, as the arguments after the chain name.
            for_each_rule() {
              case "$2" in
            ${lib.concatStrings (
              lib.mapAttrsToList (name: entry: ''
                  ${lib.escapeShellArg name})
                ${
                  lib.concatMapStrings (rule: "    \"$1\" ${lib.escapeShellArgs rule}\n") (entryRules name entry)
                }    ;;
              '') cfg.onDemandPorts
            )}
              esac
            }

            # `firewall-port __complete WORD...`: WORD... are the words after
            # `firewall-port`, the last one being typed (possibly empty). Prints
            # one candidate per line as value TAB description.
            complete_words() {
              case "$#" in
                1)
                  printf '%s\t%s\n' \
            ${
              lib.concatStrings (
                lib.mapAttrsToList (
                  name: entry:
                  "        ${
                            lib.escapeShellArgs [
                              name
                              (entrySummary entry)
                            ]
                          } \\\n"
                ) cfg.onDemandPorts
              )
            }        all "every entry"
                  ;;
                2)
                  printf '%s\t%s\n' \
                    open "accept until reboot or firewall reload" \
                    close "remove the entry's rules" \
                    status "show each rule"
                  ;;
              esac
            }

            open_rule() {
              if ! "$tool" -w -C nixos-fw "$@" -j nixos-fw-accept 2> /dev/null; then
                "$tool" -w -I nixos-fw "$@" -j nixos-fw-accept
              fi
            }

            print_rule() {
              local state=closed match="$*"
              if "$tool" -w -C nixos-fw "$@" -j nixos-fw-accept 2> /dev/null; then
                state=open
              fi
              echo "$tool $name ''${match%% -m comment*}: $state"
            }

            # Deletes the entry's rules by their line number, so the rules are
            # never parsed back into arguments; `iptables -L` shows the comment
            # as /* on-demand:<name> */.
            close_entry() {
              local number
              while
                number=$("$tool" -w -n -L nixos-fw --line-numbers |
                  awk -v tag="/* on-demand:$name */" 'index($0, tag) { print $1; exit }')
                [[ -n $number ]]
              do
                "$tool" -w -D nixos-fw "$number"
              done
            }

            if [[ ''${1-} == __complete ]]; then
              shift
              complete_words "$@"
              exit 0
            fi

            if [[ $# -eq 0 ]]; then
              set -- all status
            elif [[ $# -ne 2 ]]; then
              usage >&2
              exit 2
            fi
            case "$1" in
              -h | --help)
                usage
                exit 0
                ;;
            esac
            if [[ $1 == all ]]; then
              names=("''${ENTRIES[@]}")
            elif [[ " ''${ENTRIES[*]} " == *" $1 "* ]]; then
              names=("$1")
            else
              echo "firewall-port: no entry named '$1'" >&2
              usage >&2
              exit 2
            fi
            case "$2" in
              open | close | status) ;;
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
              for name in "''${names[@]}"; do
                case "$2" in
                  open) for_each_rule open_rule "$name" ;;
                  close) close_entry ;;
                esac
                for_each_rule print_rule "$name"
              done
            done
          '';
        }).overrideAttrs
          (old: {
            buildCommand = old.buildCommand + ''
              install -Dm444 ${zshCompletion} "$out/share/zsh/site-functions/_firewall-port"
              install -Dm444 ${bashCompletion} "$out/share/bash-completion/completions/firewall-port"
            '';
          });
    in
    {
      options.networking.firewall.onDemandPorts = lib.mkOption {
        description = ''
          Ports kept closed until `firewall-port <name> open` opens them, until
          `firewall-port <name> close`, a reboot or a firewall reload.
        '';
        default = { };
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              tcp = lib.mkOption {
                type = lib.types.listOf lib.types.port;
                default = [ ];
              };
              udp = lib.mkOption {
                type = lib.types.listOf lib.types.port;
                default = [ ];
              };
              interfaces = lib.mkOption {
                description = "Interfaces the ports open on, in iptables syntax (`+` is a wildcard); empty means every interface.";
                type = lib.types.listOf lib.types.str;
                default = [ ];
              };
            };
          }
        );
      };

      config = lib.mkMerge [
        {
          # NixOS's default, written out: a module that turns the firewall off
          # conflicts with this and fails evaluation.
          networking.firewall.enable = true;
        }
        (lib.mkIf (cfg.onDemandPorts != { }) {
          environment.systemPackages = [ firewall-port ];

          assertions = [
            {
              # firewall-port edits the iptables backend's nixos-fw chain.
              assertion = cfg.backend == "iptables";
              message = "firewall.nix: firewall-port only supports the iptables firewall backend, not ${cfg.backend}.";
            }
          ]
          ++ lib.mapAttrsToList (name: entry: {
            # firewall-port finds a name among the space-separated entry names.
            assertion = builtins.match "[a-z0-9-]+" name != null && entry.tcp ++ entry.udp != [ ];
            message = "firewall.nix: networking.firewall.onDemandPorts.${name} needs a name of [a-z0-9-] and at least one tcp or udp port.";
          }) cfg.onDemandPorts;
        })
      ];
    };
}
