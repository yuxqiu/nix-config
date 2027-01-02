# sops-update and sops-update-key: edit sops files and change who can read
# them, using only post-quantum age keys (age-keygen -pq).
#
# A key argument is one of:
#   admin                the admin key, read from Proton Pass when needed
#   /path/key.txt        an age identity file on this machine (sudo if needed)
#   [user@]host:/path    an age identity file on that host; it never leaves it
#
# The admin key is fetched once, before anything else, by pass-fetch: it asks
# for root, logs in to Proton Pass where the user's other processes cannot reach
# the login, and is logged out again before sops or the editor starts.
{
  callPackage,
  writeShellApplication,
  symlinkJoin,
  writeText,
  age,
  coreutils,
  git,
  neovim,
  openssh,
  pass-fetch,
  sops,
  yq-go,
}:
let
  # Points sops at the age identity file $1: read directly when this user
  # can, through sudo otherwise. Used both here and on remote hosts.
  useKeyFile = ''
    use_key_file() {
      if [ -r "$1" ]; then
        export SOPS_AGE_KEY_FILE="$1"
      else
        # sops splits this command with shlex, which reads printf %q quoting.
        SOPS_AGE_KEY_CMD="$(printf 'sudo cat %q' "$1")"
        export SOPS_AGE_KEY_CMD
      fi
    }
  '';

  # nvim with no shada (`-i NONE`) and no swap file (`-n`): both would leave
  # the decrypted text on disk. It is nixpkgs' plain nvim, without the owner's
  # configuration.
  editor = "nvim -n -i NONE";

  # Runs on the remote host: `run.sh <edit|reencrypt> <key> <file>`. The host
  # has sops from the sops NixOS module; nvim comes from nixpkgs for editing.
  remoteRun = writeText "sops-remote-run.sh" ''
    set -euo pipefail
    cd "$(dirname "$0")"
    mode="$1"
    key_path="$2"
    file="$3"
    unset SOPS_AGE_KEY SOPS_AGE_KEY_FILE SOPS_AGE_KEY_CMD
    ${useKeyFile}
    use_key_file "$key_path"
    case "$mode" in
      edit) nix shell nixpkgs#neovim -c env EDITOR="${editor}" sops "$file" ;;
      reencrypt) sops rotate -i "$file" && sops updatekeys -y "$file" ;;
    esac
  '';

  # Used by completeSh and lib-sh; each tool's text starts with it.
  rootSh = ''
    die() { echo "$*" >&2; exit 1; }

    # Directory holding .sops.yaml: the current one, else the git root.
    find_sops_root() {
      if [ -f .sops.yaml ]; then
        pwd
      elif root="$(git rev-parse --show-toplevel 2>/dev/null)" && [ -f "$root/.sops.yaml" ]; then
        echo "$root"
      else
        die "Could not find .sops.yaml"
      fi
    }
  '';

  # `<tool> __complete WORD...` (lib/completion/completion.zsh), answered
  # before lib-sh runs, so completing makes no temporary directory and
  # fetches no key.
  completeSh = ''
    # A key argument: admin or a local key file. [user@]host:/path is not
    # offered: listing a remote path would ssh on every Tab.
    complete_keys() {
      printf '%s\t%s\n' admin "the admin key, from Proton Pass"
      echo @files
    }

    # The git-tracked files a .sops.yaml creation rule matches, by the same
    # bash =~ test sops-update-key uses to pick a file's rule, relative to
    # the current directory; any file when there is no .sops.yaml.
    complete_sops_files() {
      local root file regex
      local -a regexes
      if ! root="$(find_sops_root 2>/dev/null)"; then
        echo @files
        return
      fi
      mapfile -t regexes < <(yq '.creation_rules[].path_regex' "$root/.sops.yaml")
      while IFS= read -r file; do
        for regex in "''${regexes[@]}"; do
          if [[ $file =~ $regex ]]; then
            printf '%s\t%s\n' "$(realpath --relative-to=. "$root/$file")" "sops file"
            break
          fi
        done
      done < <(git -C "$root" ls-files)
    }
  '';

  lib-sh = ''
    ${useKeyFile}
    # Every ssh/scp below shares one authenticated connection per host, so
    # a confirming agent (sshure) asks once instead of per command.
    ssh_ctl_dir="$(mktemp -d)"
    ssh_opts=(-o ControlMaster=auto -o "ControlPath=$ssh_ctl_dir/%C" -o ControlPersist=yes)
    # Remote arguments are quoted with printf %q, so expanding them on
    # this side before ssh sends them is intended.
    # shellcheck disable=SC2029
    rssh() { ssh "''${ssh_opts[@]}" "$@"; }
    rscp() { scp "''${ssh_opts[@]}" "$@"; }

    remote_cleanup=""
    # A file being changed and its content before: put back on any exit,
    # signals included, until the change is complete and the name emptied.
    changing=""
    original=""
    cleanup() {
      if [ -n "$changing" ]; then printf "%s\n" "$original" > "$changing"; fi
      if [ -n "$remote_cleanup" ]; then eval "$remote_cleanup" || true; fi
      for sock in "$ssh_ctl_dir"/*; do
        [ -S "$sock" ] && ssh -o "ControlPath=$sock" -O exit _ 2>/dev/null || true
      done
      rm -rf "$ssh_ctl_dir"
    }
    trap cleanup EXIT

    is_remote() {
      case "$1" in
        *:*) return 0 ;;
        *) return 1 ;;
      esac
    }

    # Fetches the admin key when any argument names it: the hidden field `key`
    # (AGE-SECRET-KEY-PQ-1...) of a custom item, so the apps mask it. It is
    # kept in an unlinked file on a tmpfs, open in this process and the ones it
    # starts: never on disk, in an argument or in the environment, and gone with
    # the last of them. Not a pipe, since sops reads the identities again for
    # every recipient it tries (sops age/keysource.go, MasterKey.Decrypt).
    admin_key_file=""
    fetch_admin_key_for() {
      local arg admin_key file fd
      for arg in "$@"; do
        if [ "$arg" = admin ]; then
          if ! { IFS= read -r -d "" admin_key < <(exec pass-fetch sops key age-admin) && wait "$!"; }; then
            die "Could not get the admin key from Proton Pass"
          fi
          file="$(mktemp -p /dev/shm sops-admin.XXXXXXXX)"
          exec {fd}<>"$file"
          rm "$file"
          admin_key_file="/dev/fd/$fd"
          printf "%s\n" "$admin_key" > "$admin_key_file"
          return
        fi
      done
    }

    # Points sops at the identity of a local key (admin or a path).
    use_identity() {
      unset SOPS_AGE_KEY SOPS_AGE_KEY_FILE SOPS_AGE_KEY_CMD
      case "$1" in
        admin)
          export SOPS_AGE_KEY_FILE="$admin_key_file"
          ;;
        *)
          use_key_file "$1"
          ;;
      esac
    }

    # Prints the age recipient (public key) of a key argument. Host keys
    # have a world-readable `<key>.pub` next to them (written by the sops
    # NixOS module), so reading one needs no root and no age on the host.
    recipient_of() {
      local recipient
      case "$1" in
        admin)
          recipient="$(age-keygen -y "$admin_key_file")"
          ;;
        *:*)
          recipient="$(rssh -n "''${1%%:*}" cat "$(printf "%q" "''${1#*:}.pub")")"
          ;;
        *)
          if [ -f "$1.pub" ]; then
            recipient="$(cat "$1.pub")"
          elif [ -r "$1" ]; then
            recipient="$(age-keygen -y "$1")"
          else
            recipient="$(sudo "$(command -v age-keygen)" -y "$1")"
          fi
          ;;
      esac
      require_pq "$recipient" "$1"
      printf "%s\n" "$recipient"
    }

    # A file is only as strong as its weakest recipient, and sops does not
    # apply age's rule against mixing post-quantum and classic recipients,
    # so every recipient must be post-quantum.
    require_pq() {
      case "$1" in
        age1pq1*) ;;
        *) die "Not a post-quantum age key (age1pq1...): ''${2}" ;;
      esac
    }

    # remote_sops <edit|reencrypt> <host:key> <local file> <path rel. to .sops.yaml> <.sops.yaml>
    # Each step stops it by itself: `set -e` does nothing in a function called
    # in a condition.
    remote_sops() {
      local mode="$1" spec="$2" local_file="$3" rel="$4" sops_yaml="$5"
      local host="''${spec%%:*}" key="''${spec#*:}" rdir
      rdir="$(rssh -n "$host" mktemp -d)" || return 1
      remote_cleanup="rssh -n $(printf "%q" "$host") rm -rf $(printf "%q" "$rdir")"
      rssh -n "$host" mkdir -p "$(printf "%q" "$rdir/$(dirname "$rel")")" || return 1
      rscp -q ${remoteRun} "$host:$rdir/run.sh" || return 1
      rscp -q "$local_file" "$host:$rdir/$rel" || return 1
      rscp -q "$sops_yaml" "$host:$rdir/.sops.yaml" || return 1
      rssh -t "$host" "$(printf "%q " bash "$rdir/run.sh" "$mode" "$key" "$rel")" || return 1
      rscp -q "$host:$rdir/$rel" "$local_file"
    }
  '';

  runtimeInputs = [
    age
    coreutils
    git
    openssh
    pass-fetch
    sops
    yq-go
  ];

  sops-update = callPackage ../lib/completion { } (writeShellApplication {
    name = "sops-update";
    runtimeInputs = runtimeInputs ++ [ neovim ];
    text = ''
      ${rootSh}
      ${completeSh}
      if [ "''${1-}" = __complete ]; then
        shift
        case $# in
          1) complete_keys ;;
          2) complete_sops_files ;;
        esac
        exit 0
      fi

      ${lib-sh}

      if [ "$#" -ne 2 ]; then
        echo "Usage: sops-update <key> <file>" >&2
        echo "  <key>: admin, a local key path, or [user@]host:/path" >&2
        exit 1
      fi
      key="$1"
      file="$2"
      fetch_admin_key_for "$key"

      sops_root="$(find_sops_root)"
      if is_remote "$key"; then
        remote_sops edit "$key" "$(realpath "$file")" \
          "$(realpath --relative-to="$sops_root" "$file")" "$sops_root/.sops.yaml"
      else
        use_identity "$key"
        EDITOR="${editor}" sops "$file"
      fi
    '';
  });

  sops-update-key = callPackage ../lib/completion { } (writeShellApplication {
    name = "sops-update-key";
    inherit runtimeInputs;
    text = ''
      ${rootSh}
      ${completeSh}
      if [ "''${1-}" = __complete ]; then
        shift
        case $# in
          1)
            printf '%s\t%s\n' \
              add "give <key> access to <file>" \
              remove "take access from <key>" \
              replace "swap the host key named after <file> for <key>"
            ;;
          2 | 3) complete_keys ;;
          4) complete_sops_files ;;
        esac
        exit 0
      fi

      ${lib-sh}

      usage() {
        echo "Usage: sops-update-key <add|remove|replace> <decrypt_key> <key> <file>" >&2
        echo "Keys are admin, a local key path, or [user@]host:/path" >&2
        echo "  <decrypt_key>: a key that can read <file> now" >&2
        echo "  add:     give <key> access to <file>" >&2
        echo "  remove:  take access from <key> (may be <decrypt_key> itself)" >&2
        echo "  replace: swap the host key named after <file> (cedrus.yaml: &cedrus)" >&2
        echo "           for <key>; the old key loses access" >&2
        echo "Only the .sops.yaml rule matching <file> changes; <file> gets a new data key." >&2
        exit 1
      }

      [ "$#" -eq 4 ] || usage
      mode="$1"
      decrypt_key="$2"
      key="$3"
      file="$4"
      case "$mode" in add | remove | replace) ;; *) usage ;; esac
      [ -f "$file" ] || die "No such file: $file"
      fetch_admin_key_for "$decrypt_key" "$key"

      sops_root="$(find_sops_root)"
      sops_yaml="$sops_root/.sops.yaml"
      file_abs="$(realpath "$file")"
      file_rel="$(realpath --relative-to="$sops_root" "$file")"

      # The one creation rule sops uses for this file.
      rule=""
      i=0
      while IFS= read -r regex; do
        if [[ "$file_rel" =~ $regex ]]; then
          [ -z "$rule" ] || die "More than one .sops.yaml rule matches $file_rel"
          rule="$i"
        fi
        i=$((i + 1))
      done < <(yq '.creation_rules[].path_regex' "$sops_yaml")
      [ -n "$rule" ] || die "No .sops.yaml rule matches $file_rel"
      export I="$rule"
      [ "$(yq '.creation_rules[env(I)].key_groups | length' "$sops_yaml")" = 1 ] ||
        die "Rule for $file_rel must have exactly one key group"

      # Read once into a variable: piping yq into `grep -q` under pipefail
      # fails whenever grep exits before yq finishes writing.
      recipients="$(yq 'explode(.) | .creation_rules[env(I)].key_groups[0].age[]' "$sops_yaml")"
      while IFS= read -r r; do require_pq "$r" "a key in the rule for $file_rel"; done <<<"$recipients"

      V="$(recipient_of "$key")"
      export V
      # Anchor already naming this key in `keys:`, if any.
      N="$(yq '.keys[] | select(. == strenv(V)) | anchor' "$sops_yaml")"
      export N
      # The name a key gets for the file it is added for (cedrus.yaml gives
      # &cedrus), matching the host keys; replace finds the key by it.
      F="$(basename "$file_rel")"
      F="''${F%.*}"
      export F

      original="$(cat "$sops_yaml")"
      changing="$sops_yaml"
      case "$mode" in
        add)
          if grep -Fxq "$V" <<<"$recipients"; then
            die "Key already in the rule for $file_rel"
          fi
          if [ -z "$N" ]; then
            N="$F"
            if [ "$(yq '[.keys[] | select(anchor == strenv(N))] | length' "$sops_yaml")" != 0 ]; then
              die "Another key is already named &$N in .sops.yaml"
            fi
            yq -i '.keys += [strenv(V)] | .keys[-1] anchor = strenv(N)' "$sops_yaml"
          fi
          yq -i '.creation_rules[env(I)].key_groups[0].age += ["_"]
            | .creation_rules[env(I)].key_groups[0].age[-1] alias = strenv(N)' "$sops_yaml"
          ;;
        remove)
          if ! grep -Fxq "$V" <<<"$recipients"; then
            die "Key not in the rule for $file_rel"
          fi
          [ "$(wc -l <<<"$recipients")" -gt 1 ] || die "Refusing to remove the last key of $file_rel"
          # The rule names its keys by alias, so a key without an anchor
          # cannot be found in it to delete.
          [ -n "$N" ] || die "Key in the rule for $file_rel has no &anchor in .sops.yaml; give it one in keys: and refer to it by alias"
          yq -i 'del(.creation_rules[env(I)].key_groups[0].age[] | select(alias == strenv(N)))' "$sops_yaml"
          if [ "$(yq '[.creation_rules[].key_groups[].age[] | select(alias == strenv(N))] | length' "$sops_yaml")" = 0 ]; then
            yq -i 'del(.keys[] | select(anchor == strenv(N)))' "$sops_yaml"
          fi
          ;;
        replace)
          if grep -Fxq "$V" <<<"$recipients"; then
            die "Key already in the rule for $file_rel"
          fi
          [ -z "$N" ] || die "Key already in .sops.yaml as &$N"
          [ "$(yq '[.creation_rules[env(I)].key_groups[0].age[] | select(alias == strenv(F))] | length' "$sops_yaml")" = 1 ] ||
            die "The rule for $file_rel has no key named &$F; give the key access with add"
          # Every file whose rule names &F would need re-encrypting, but only
          # $file_rel is.
          [ "$(yq '[.creation_rules[].key_groups[].age[] | select(alias == strenv(F))] | length' "$sops_yaml")" = 1 ] ||
            die "&$F is named by other rules too; replace it only for $file_rel by hand"
          yq -i '(.keys[] | select(anchor == strenv(F))) = strenv(V)' "$sops_yaml"
          ;;
      esac

      # Rotate first: it needs a key that can read the file now, which a
      # removed decrypt key no longer is after updatekeys. updatekeys then
      # wraps the new data key for the rule's keys only.
      if ! if is_remote "$decrypt_key"; then
        remote_sops reencrypt "$decrypt_key" "$file_abs" "$file_rel" "$sops_yaml"
      else
        use_identity "$decrypt_key"
        (cd "$sops_root" && sops rotate -i "$file_rel" && sops updatekeys -y "$file_rel")
      fi; then
        die "Re-encrypting $file_rel failed; .sops.yaml restored"
      fi
      changing=""
      echo "$mode: done; review and commit .sops.yaml and $file_rel" >&2
    '';
  });
in
symlinkJoin {
  name = "sops-tools";
  paths = [
    sops-update
    sops-update-key
  ];
}
