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
          config.programs.nix-update-git.package
          prune-pins
        ];
        # nix-update-git moves input tags (`?ref=v1.2`) in the modules, so
        # flake.nix is regenerated before the inputs are updated.
        text = ''
          # write-flake writes flake.nix into the current directory.
          if [ ! -f flake.lock ]; then
            echo "os-update: no flake.lock here; run it from the flake root" >&2
            exit 1
          fi
          # It skips a package it can't update and exits non-zero: finish the
          # rest, then fail at the end.
          update_failed=
          nix-update-git update --rule all . || update_failed=1
          nix run .#write-flake
          nix flake update
          # An updated input can bring a new nested input that should follow
          # ours. write-flake adds the line, and the next run puts it in the
          # layout check-flake-file expects, so repeat until nothing changes.
          previous=
          while [ "$previous" != "$(cat flake.nix)" ]; do
            previous="$(cat flake.nix)"
            nix run .#write-flake
          done
          prune-pins
          if [ -n "$update_failed" ]; then
            echo "os-update: nix-update-git skipped some updates; see its errors above" >&2
            exit 1
          fi
        '';
      };

      # Removes each pin of multiverse.lock (see modules/nix/nixpkgs.nix)
      # whose package nixpkgs builds again: cache.nixos.org has nixpkgs' own
      # build of it, at the locked nixpkgs, for every host system it is
      # available on. Hydra fills that cache, so a cached path means the build
      # passed. Run from the flake root, after the lock is updated.
      prune-pins = pkgs.writeShellApplication {
        name = "prune-pins";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.curl
          pkgs.jq
        ];
        text = ''
          pins_file=multiverse.lock
          if [ ! -f "$pins_file" ]; then
            echo "prune-pins: no $pins_file here; run it from the flake root" >&2
            exit 1
          fi
          names="$(jq -c '.pins | keys' "$pins_file")"
          if [ "$names" = "[]" ]; then
            exit 0
          fi

          systems="$(nix eval --json .#nixosConfigurations --apply \
            'cs: builtins.attrNames (builtins.listToAttrs (map (c: { name = c.pkgs.stdenv.hostPlatform.system; value = null; }) (builtins.attrValues cs)))' \
            | jq -r '.[]')"

          # Per system and pin: nixpkgs' output path at the locked nixpkgs
          # (plain config, as Hydra builds it), "unavailable" when the
          # package does not support the system, or "unevaluable" (marked
          # broken, unfree, removed). A pin's name is an attribute path
          # (`pkgsStatic.qemu-user`), as in modules/nix/nixpkgs.nix.
          paths="{}"
          for system in $systems; do
            system_paths="$(nix eval --json --inputs-from . "nixpkgs#legacyPackages.$system" --apply "
              p: builtins.listToAttrs (map (n: {
                name = n;
                value =
                  let pkg = p.lib.attrByPath (p.lib.splitString \".\" n) null p; in
                  if pkg == null then \"unevaluable\"
                  else if !(p.lib.meta.availableOn p.stdenv.hostPlatform pkg) then \"unavailable\"
                  else let r = builtins.tryEval pkg.outPath; in if r.success then r.value else \"unevaluable\";
              }) (builtins.fromJSON '''$names'''))
            ")"
            paths="$(jq -c --arg s "$system" --argjson p "$system_paths" '. + {($s): $p}' <<<"$paths")"
          done

          drop=()
          for name in $(jq -r '.[]' <<<"$names"); do
            cached_somewhere=false
            keep_because=""
            for system in $systems; do
              path="$(jq -r --arg s "$system" --arg n "$name" '.[$s][$n]' <<<"$paths")"
              case "$path" in
                unavailable) continue ;;
                unevaluable)
                  keep_because="nixpkgs' $name does not evaluate on $system"
                  break
                  ;;
              esac
              hash="$(basename "$path" | cut -c1-32)"
              status="$(curl -s -o /dev/null -w '%{http_code}' --max-time 30 "https://cache.nixos.org/$hash.narinfo" || true)"
              case "$status" in
                200) cached_somewhere=true ;;
                404)
                  keep_because="$system build $path is not on cache.nixos.org"
                  break
                  ;;
                *)
                  echo "prune-pins: cache.nixos.org answered '$status' for $path; nothing changed" >&2
                  exit 1
                  ;;
              esac
            done
            if [ -z "$keep_because" ] && [ "$cached_somewhere" = false ]; then
              keep_because="$name is available on none of: $systems"
            fi
            if [ -z "$keep_because" ]; then
              echo "prune-pins: dropping $name: nixpkgs' build is cached"
              drop+=("$name")
            else
              echo "prune-pins: keeping $name ($keep_because)"
            fi
          done

          if [ "''${#drop[@]}" -gt 0 ]; then
            kept="$(jq 'del(.pins[$ARGS.positional[]])' "$pins_file" --args "''${drop[@]}")"
            printf '%s\n' "$kept" > "$pins_file"
          fi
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
