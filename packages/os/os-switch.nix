# os-switch <host> [user@host] [--boot] [--build-on local|remote] [nh flags...]
#
# Switches this flake's NixOS host, run from the flake root. --boot makes
# the new generation the boot default without activating it (nh os boot),
# for a change that should only take effect at a reboot. In a
# specialisation (os-spec), the new generation's base becomes the boot entry
# and the same specialisation of it is entered until reboot. `nix` and
# `hm-news` come from PATH: the system's Nix, matching the daemon, and the
# new generation's hm-news.
{
  callPackage,
  writeShellApplication,
  jq,
  nh,
  openssh,
  os-spec,
}:
callPackage ../../lib/completion { } (writeShellApplication {
  name = "os-switch";
  # The command run on the target over ssh is built here on purpose,
  # with every value quoted by `printf %q`.
  excludeShellChecks = [ "SC2029" ];
  runtimeInputs = [
    jq
    nh
    openssh
    os-spec
  ];
  text = builtins.readFile ./_lib/complete.sh + ''
    # `os-switch __complete WORD...` (lib/completion/completion.zsh): the
    # host, then a target from ssh's hosts, then --boot and (after a target)
    # --build-on with its value, each once, as the parser below reads them.
    if [ "''${1-}" = __complete ]; then
      shift
      if [ $# -eq 1 ]; then
        complete_flake_hosts
        exit 0
      fi
      words=("''${@:2:$#-2}")
      i=0
      has_target=""
      if [ "''${#words[@]}" -gt 0 ] && [[ ''${words[0]} != -* ]]; then
        has_target=1
        i=1
      fi
      boot=""
      build_on=""
      while [ "$i" -lt "''${#words[@]}" ]; do
        case ''${words[i]} in
          --boot) boot=1; i=$((i + 1)) ;;
          --build-on) build_on=1; i=$((i + 2)) ;;
          # nh's flags from here on.
          *) exit 0 ;;
        esac
      done
      if [ "$i" -gt "''${#words[@]}" ]; then
        printf '%s\t%s\n' \
          local "evaluate and build here, copy the closure over" \
          remote "upload the flake; the target evaluates and builds"
        exit 0
      fi
      [ "''${#words[@]}" -gt 0 ] || echo @hosts
      [ -n "$boot" ] || printf '%s\t%s\n' --boot "make it the boot default without activating it"
      [ -z "$has_target" ] || [ -n "$build_on" ] || printf '%s\t%s\n' --build-on "where to evaluate and build"
      exit 0
    fi

    usage() {
      echo "Usage: os-switch <flake-output-name> [user@host] [--boot] [--build-on local|remote] [nh flags...]"
      echo "Example: os-switch cedrus"
      echo "Example: os-switch cedrus --ask -- --show-trace"
      echo "Example: os-switch dracaena root@<ip>"
      echo "Example: os-switch dracaena root@<ip> --boot"
      echo "Example: os-switch dracaena root@<ip> --build-on remote"
      exit 1
    }
    if [ $# -eq 0 ] || [[ "$1" == -* ]]; then
      usage
    fi
    host="$1"
    shift
    # A second argument not starting with "-" is the remote target. Then
    # this tool's flags; everything after them goes to nh unchanged.
    target=""
    if [ $# -gt 0 ] && [[ "$1" != -* ]]; then
      target="$1"
      shift
    fi
    action=switch
    build_on=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --boot) action=boot; shift ;;
        --build-on)
          [ -n "$target" ] && [ $# -ge 2 ] || usage
          build_on="$2"
          shift 2
          ;;
        *) break ;;
      esac
    done

    if [ -z "$target" ]; then
      if [ "$action" = boot ]; then
        # Nothing is activated, so there is no news yet and no
        # specialisation to enter; the base generation is the boot entry.
        nh os boot . -H "$host" --no-specialisation "$@"
        exit 0
      fi
      if [ -e /etc/specialisation ]; then
        # nh would switch into the running specialisation and make it
        # the boot default; keep it temporary instead: the new
        # generation's base becomes the boot entry, then the same
        # specialisation of it is entered until reboot.
        spec="$(cat /etc/specialisation)"
        nh os boot . -H "$host" --no-specialisation "$@"
        os-spec "$spec"
      else
        nh os switch . -H "$host" "$@"
      fi
      # From PATH, not runtimeInputs: the profile now points at the new
      # generation, whose hm-news carries the new news.
      hm-news --notify
    else
      # By default this host evaluates and the target builds (nh
      # --build-host). That fails if evaluation needs a package built
      # that no trusted cache has signed: Nix builds it on the target and
      # this host refuses the unsigned copy. --build-on overrides it:
      # - remote: upload the flake and every locked input (so the target
      #   never fetches, private inputs included) and run nh on the
      #   target, taken from the flake's own nixpkgs so the target needs
      #   no nh of its own; the target evaluates and builds.
      # - local: evaluate and build here; nh copies the closure over.
      # Logging in as root needs no sudo on the target.
      elevation=auto
      [[ "$target" == root@* ]] && elevation=none
      case "$build_on" in
        "")
          nh os "$action" . -H "$host" --build-host "$target" --target-host "$target" -e "$elevation" "$@"
          ;;
        remote)
          archive="$(nix flake archive --json --no-check-sigs --to "ssh-ng://$target" .)"
          flake="$(jq -r .path <<<"$archive")"
          nixpkgs="$(jq -r .inputs.nixpkgs.path <<<"$archive")"
          ssh -t "$target" "$(printf '%q ' nix run "path:$nixpkgs#nh" -- \
            os "$action" "path:$flake" -H "$host" -e "$elevation" "$@")"
          ;;
        local)
          nh os "$action" . -H "$host" --target-host "$target" -e "$elevation" "$@"
          ;;
        *) echo "--build-on takes local or remote, not $build_on" >&2; exit 1 ;;
      esac
    fi
  '';
})
