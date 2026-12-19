# os-switch <host> [user@host [--build-on local|remote]] [nh os switch flags...]
#
# Switches this flake's NixOS host, run from the flake root. In a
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
    # `os-switch __complete WORD...` (lib/completion/completion.zsh): the host, then a
    # target from ssh's hosts, then --build-on and its value after a target.
    if [ "''${1-}" = __complete ]; then
      shift
      case $# in
        1) complete_flake_hosts ;;
        2) echo @hosts ;;
        3) [[ $2 == -* ]] || printf '%s\t%s\n' --build-on "where to evaluate and build" ;;
        4)
          [ "$3" != --build-on ] || printf '%s\t%s\n' \
            local "evaluate and build here, copy the closure over" \
            remote "upload the flake; the target evaluates and builds"
          ;;
      esac
      exit 0
    fi

    usage() {
      echo "Usage: os-switch <flake-output-name> [user@host [--build-on local|remote]] [nh os switch flags...]"
      echo "Example: os-switch cedrus"
      echo "Example: os-switch cedrus --ask -- --show-trace"
      echo "Example: os-switch dracaena root@<ip>"
      echo "Example: os-switch dracaena root@<ip> --build-on remote"
      exit 1
    }
    if [ $# -eq 0 ] || [[ "$1" == -* ]]; then
      usage
    fi
    host="$1"
    shift
    # A second argument not starting with "-" is the remote target;
    # everything after it goes to `nh os switch` unchanged.
    if [ $# -eq 0 ] || [[ "$1" == -* ]]; then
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
      target="$1"
      shift
      # By default this host evaluates and the target builds (nh
      # --build-host). That fails if evaluation needs a package built
      # that no trusted cache has signed: Nix builds it on the target and
      # this host refuses the unsigned copy. --build-on overrides it:
      # - remote: upload the flake and every locked input (so the target
      #   never fetches, private inputs included) and run nh on the
      #   target, taken from the flake's own nixpkgs so the target needs
      #   no nh of its own; the target evaluates and builds.
      # - local: evaluate and build here; nh copies the closure over.
      build_on=""
      if [ "''${1:-}" = --build-on ]; then
        [ $# -ge 2 ] || usage
        build_on="$2"
        shift 2
      fi
      # Logging in as root needs no sudo on the target.
      elevation=auto
      [[ "$target" == root@* ]] && elevation=none
      case "$build_on" in
        "")
          nh os switch . -H "$host" --build-host "$target" --target-host "$target" -e "$elevation" "$@"
          ;;
        remote)
          archive="$(nix flake archive --json --no-check-sigs --to "ssh-ng://$target" .)"
          flake="$(jq -r .path <<<"$archive")"
          nixpkgs="$(jq -r .inputs.nixpkgs.path <<<"$archive")"
          ssh -t "$target" "$(printf '%q ' nix run "path:$nixpkgs#nh" -- \
            os switch "path:$flake" -H "$host" -e "$elevation" "$@")"
          ;;
        local)
          nh os switch . -H "$host" --target-host "$target" -e "$elevation" "$@"
          ;;
        *) echo "--build-on takes local or remote, not $build_on" >&2; exit 1 ;;
      esac
    fi
  '';
})
