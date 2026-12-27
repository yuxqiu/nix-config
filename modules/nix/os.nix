{ inputs, ... }:
{
  flake.modules.homeManager.os =
    { config, pkgs, ... }:
    let
      # Run from the flake root. `nix` is deliberately taken from PATH, not
      # runtimeInputs, so it is the system's Nix (matching the daemon and
      # `nix.package`) like nh uses internally.
      os-update = pkgs.writeShellApplication {
        name = "os-update";
        runtimeInputs = [
          pkgs.flake-edit
          inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.nix-update-git
        ];
        text = ''
          flake-edit follow
          nix-update-git -u . --rules all
          nix flake update
        '';
      };

      # Home Manager's own `news` command only works for standalone installs.
      # This reads the news of the generation it was built with and shares
      # Home Manager's read-state file, mirroring `home-manager news`.
      hm-news = pkgs.writeShellApplication {
        name = "hm-news";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.jq
          pkgs.less
        ];
        text = ''
          news="${config.news.json.output}"
          data_dir="''${XDG_DATA_HOME:-$HOME/.local/share}/home-manager"
          read_ids="$data_dir/news-read-ids"

          mkdir -p "$data_dir"
          touch "$read_ids"

          # Relevant entries, newest first, each flagged with whether it was read.
          entries() {
            jq --rawfile ids "$read_ids" '
              ($ids | split("\n") | map(select(length > 0) | {(.): true}) | add // {}) as $read
              | [.entries[] | select(.condition)]
              | sort_by(.time) | reverse
              | map(. + {read: ($read[.id] // false)})
            ' "$news"
          }

          case "''${1:-}" in
            "")
              rendered_news="$(mktemp)"
              trap 'rm -f "$rendered_news"' EXIT
              entries | jq -r '.[]
                | "* \(.time | sub("T"; " ") | sub("\\+00:00$"; "")) [\(if .read then "read" else "unread" end)]\n\n  \(.message | gsub("\n"; "\n  "))\n"' > "$rendered_news"
              # shellcheck disable=SC2086
              ''${PAGER:-less -R} < "$rendered_news"
              { cat "$read_ids"; jq -r '.entries[].id' "$news"; } | sort -u > "$read_ids.new"
              mv -f "$read_ids.new" "$read_ids"
              ;;
            --notify)
              [ "$(jq -r .display "$news")" = silent ] && exit 0
              unread="$(entries | jq 'map(select(.read | not)) | length')"
              if [ "$unread" -eq 1 ]; then
                echo "There is 1 unread and relevant Home Manager news item. Read it by running \"hm-news\"."
              elif [ "$unread" -gt 1 ]; then
                echo "There are $unread unread and relevant Home Manager news items. Read them by running \"hm-news\"."
              fi
              ;;
            *)
              echo "Usage: hm-news [--notify]" >&2
              exit 1
              ;;
          esac
        '';
      };
    in
    {
      # hm-news's read state. Kept as a directory: it saves by renaming a new
      # file over news-read-ids, which a kept single file cannot take.
      persistence.directories = [ ".local/share/home-manager" ];
      home.packages = [
        os-update
        inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.os-switch
        inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.os-spec
        inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.os-install
        inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.os-flash
        hm-news
      ];
    };

  # For a machine that runs NixOS but not yet this flake (e.g. fresh from the
  # graphical installer): `nix --extra-experimental-features 'nix-command
  # flakes' develop .#bootstrap` from a checkout.
  perSystem =
    { pkgs, self', ... }:
    {
      devShells.bootstrap = pkgs.mkShell {
        packages = [
          self'.packages.os-bootstrap
          self'.packages.sops-tools
          pkgs.mkpasswd
          pkgs.git
        ];
        shellHook = ''
          cat <<'EOF'
          Bringing this machine into the flake as <host>:
            1. Create profiles/hosts/<host>/ (start from cedrus or dracaena), add the
               host to globals/tailnet.nix, add a .sops.yaml rule for
               profiles/hosts/<host>/secrets/<host>.yaml with only the admin key,
               create it with `sops-update admin <file>`, write the host's disks.nix
               with every mount (/etc/nixos/hardware-configuration.nix lists the
               installer's), and `git add` it all.
            2. os-bootstrap <host>
               Makes the host key, grants it, writes the detected hardware without
               mounts (it prints the mounts for disks.nix), and lists secrets still
               missing (e.g. password hashes: `mkpasswd -m yescrypt`, then
               `sops-update admin <file>`).
               Rerun until it says Ready.
            3. Run the command it prints (nixos-rebuild boot), then reboot.
          EOF
        '';
      };
    };
}
