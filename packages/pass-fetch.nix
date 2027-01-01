# pass-fetch VAULT FIELD TITLE...: prints that field of each item, NUL after
# each, from a Proton Pass login made for this run.
#
# A login can read every vault, so the user's other processes must not reach it
# while it exists. It lives in a transient system unit that runs as a user of
# its own (DynamicUser=): the login files are in that user's runtime directory
# (a tmpfs), and its processes are another user's. systemd logs out when the
# unit stops, however it stops. Starting such a unit needs root.
#
# The values are good only if it exits with 0: a failed logout comes after them.
# It is only as good as the terminal it is started from: a process that controls
# that terminal can show a login link of its own (docs/THREAT_MODEL.md, "SSH
# keys for agents").
{
  lib,
  writeShellApplication,
  coreutils,
  jq,
  proton-pass-cli,
  systemd,
}:
let
  # The login, readable only by the unit's user. The key that encrypts it lies
  # next to it (`fs`): the logout is a separate process and needs it. pass-cli's
  # telemetry and update check are off.
  sessionEnv = {
    PROTON_PASS_KEY_PROVIDER = "fs";
    PROTON_PASS_DISABLE_TELEMETRY = "1";
    PROTON_PASS_NO_UPDATE_CHECK = "1";
  };

  # In the unit.
  fetch = writeShellApplication {
    name = "pass-fetch-in-unit";
    runtimeInputs = [
      coreutils
      jq
      proton-pass-cli
    ];
    runtimeEnv = sessionEnv;
    text = ''
      export PROTON_PASS_SESSION_DIR="$RUNTIME_DIRECTORY"
      vault="$1"
      field="$2"
      shift 2
      pass-cli login >&2

      items="$(pass-cli item list --vault-name "$vault" --filter-state active --output json)"
      ids=()
      failed=""
      for title in "$@"; do
        mapfile -t matches < <(jq -r --arg title "$title" '.items[] | select(.title == $title) | .id' <<<"$items")
        case ''${#matches[@]} in
          0) failed=1; echo "pass-fetch: no item named '$title' in the vault $vault" >&2 ;;
          1) ids+=("''${matches[0]}") ;;
          *) failed=1; echo "pass-fetch: ''${#matches[@]} items are named '$title' in the vault $vault" >&2 ;;
        esac
      done
      if [ -n "$failed" ]; then
        echo "pass-fetch: the vault $vault has:" >&2
        jq -r '.items[] | "  " + .title' <<<"$items" >&2
        exit 1
      fi

      for id in "''${ids[@]}"; do
        # An id may start with a dash.
        pass-cli item view --vault-name "$vault" --item-id="$id" --field "$field"
        printf '\0'
      done
    '';
  };

  # Runs when the unit stops, also after a signal or a crash.
  logout = writeShellApplication {
    name = "pass-fetch-logout";
    runtimeInputs = [ proton-pass-cli ];
    runtimeEnv = sessionEnv;
    text = ''
      export PROTON_PASS_SESSION_DIR="$RUNTIME_DIRECTORY"
      if ! pass-cli logout >&2; then
        echo "pass-fetch: LOGOUT FAILED. The Proton Pass session is still valid on Proton's side;" >&2
        echo "pass-fetch: revoke it at https://account.proton.me (Security and privacy, Session management)." >&2
        exit 1
      fi
    '';
  };
in
writeShellApplication {
  name = "pass-fetch";
  runtimeInputs = [
    coreutils
    systemd
  ];
  text = ''
    if [ $# -lt 3 ]; then
      echo "Usage: pass-fetch VAULT FIELD TITLE..." >&2
      exit 2
    fi
    # bash starts `< <(pass-fetch ...)` with SIGINT ignored, and a shell cannot
    # trap a signal that was ignored when it started (bash(1), "SIGNALS"), so
    # Ctrl-C needs the default restored first.
    if [ "$EUID" -ne 0 ]; then
      exec env --default-signal=INT sudo "$0" "$@"
    elif [ -n "$(trap -p INT)" ]; then
      exec env --default-signal=INT "$0" "$@"
    fi

    unit="pass-fetch-$$"
    # A signal is only recorded, and ends the wait below: the login is always
    # stopped after it, and a second signal cannot cut that short.
    signal_status=""
    runner=""
    # shellcheck disable=SC2329 # called by the traps
    stop_waiting() {
      signal_status="$1"
      [ -z "$runner" ] || kill "$runner" 2>/dev/null || true
    }
    trap 'stop_waiting 129' HUP
    trap 'stop_waiting 130' INT
    trap 'stop_waiting 143' TERM

    # RuntimeMaxSec: ends a login nobody is waiting for any more (this script
    # was killed). pass-cli waits 10 min for the browser
    # (pass/src/auth/web_login.rs, MAX_POLL_ATTEMPTS); 5 more to fetch.
    systemd-run --quiet --collect --pipe --wait \
      --unit="$unit" --description="Fetch items from Proton Pass" \
      --property=DynamicUser=yes \
      --property=RuntimeDirectory="$unit" \
      --property=ProtectHome=yes \
      --property=RuntimeMaxSec=15min \
      --property=ExecStopPost=${lib.getExe logout} \
      ${lib.getExe fetch} "$@" </dev/null &
    runner=$!
    # A signal that came before `runner` was set.
    [ -z "$signal_status" ] || kill "$runner" 2>/dev/null || true

    # Ends with the unit, which has then logged out, or with a signal.
    status=0
    wait "$runner" || status=$?
    trap "" INT TERM HUP
    wait "$runner" 2>/dev/null || true
    # Logs out and waits for it, unless the unit has ended.
    systemctl stop "$unit" 2>/dev/null || true
    exit "''${signal_status:-$status}"
  '';
}
