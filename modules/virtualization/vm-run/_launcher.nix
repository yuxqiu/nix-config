# vm-run: start a throwaway microVM from a template, run one command in it,
# and discard the VM when the command exits.
#
#   vm-run <template> [-A] [-p DIR[:ro]]... [--cpus N] [--mem SIZE] [-- COMMAND...]
#                                         run COMMAND (default: a login shell)
#   vm-run attach [-A] <id> [-- COMMAND...]
#                                         another session in a running VM
#   vm-run mount [--ro] <id> DIR [NAME]   map DIR into a running VM at <workMount>/NAME
#   vm-run umount <id> NAME               unmap it
#   vm-run ls                             VMs and their mapped directories
#   vm-run stop <id>                      kill a VM (e.g. one left by a killed vm-run)
#   vm-run templates                      template names
#
# Shell completion: `vm-run __complete WORD...` prints the candidates for the
# last WORD, and the shared zsh and bash files in lib/completion/ only hand
# them to the shell, so the rules of what goes where live here, beside the
# argument parsing they follow.
#
# Everything runs as the calling user. QEMU needs only /dev/kvm and
# /dev/vhost-vsock, which systemd's udev rules make world-accessible. The host
# reaches the guest's sshd over vsock (systemd-ssh-proxy), which is not tied
# to a network namespace.
#
# Network isolation and mapped directories: ./_namespaces.nix.
#
# Each run gets a fresh SSH key and a random vsock CID, kept with the pid, the
# console log and any disk images the template declares in
# $XDG_CACHE_HOME/vm-run/<id>, which is removed when the run ends. That
# directory must be on disk, not tmpfs: disk images grow there.
#
# The runners take their per-run values from the environment, which every
# backend (./_backends, the host's `programs.vm-run.backend`) turns into
# its hypervisor's arguments when the VM starts:
# VM_RUN_DIR (holds key.pub and work), VM_RUN_CID, VM_RUN_SEED,
# VM_RUN_STORAGE (the storage directory, empty without one) and, when not
# empty, VM_RUN_CPUS and VM_RUN_MEM.
#
# A template may have seed programs (the guest's `vm-run.seeds`): vm-run runs
# each on the host before boot with the run's seed directory, empty at the
# start, which the guest copies into its user's home.
#
# A template may name a storage directory (the guest's `vm-run.storage`):
# $XDG_DATA_HOME/vm-run/storage/<name>, created on first use, kept across runs
# and passed to the runner as VM_RUN_STORAGE. Delete it to reset what the
# template keeps.
#
# After boot, vm-run lists the guest's failed units and, for a template with
# storage, refuses the session unless the storage view is mounted.
{
  lib,
  callPackage,
  writeShellApplication,
  coreutils,
  diffutils,
  findutils,
  gawk,
  openssh,
  systemd,
  util-linux,
  # The values the launcher and every guest share (vm-run.nix's `guest`).
  guest,
  # Template name -> { runner (microvm.nix's runner, which also starts
  # the share servers); seeds (a list of programs);
  # storage (a directory name, or null) }.
  templates,
}:
let
  inherit (guest) workMount;

  namespaces = callPackage ./_namespaces.nix { inherit guest; };
in
callPackage ../../../lib/completion { } (writeShellApplication {
  name = "vm-run";
  runtimeInputs = [
    coreutils
    diffutils
    findutils
    gawk
    openssh
    util-linux
  ];
  text = ''
    declare -A runners=(
      ${lib.concatStrings (
        lib.mapAttrsToList (name: t: "[${lib.escapeShellArg name}]=${t.runner}\n") templates
      )}
    )
    # Run template $1's seed programs, each with the seed directory $2.
    run_seeds() {
      case $1 in
        ${lib.concatStrings (
          lib.mapAttrsToList (name: t: ''
            ${lib.escapeShellArg name})
              ${lib.concatMapStrings (program: ''
                ${lib.escapeShellArg (lib.getExe program)} "$2" \
                  || die "seed program ${lib.getName program} of '$1' failed"
              '') t.seeds}
              ;;
          '') templates
        )}
      esac
    }
    # Template name -> storage directory name, for templates that have one.
    declare -A storages=(
      ${lib.concatStrings (
        lib.mapAttrsToList (
          name: t: lib.optionalString (t.storage != null) "[${lib.escapeShellArg name}]=${t.storage}\n"
        ) templates
      )}
    )
    state_root="''${XDG_CACHE_HOME:-$HOME/.cache}/vm-run"
    storage_root="''${XDG_DATA_HOME:-$HOME/.local/share}/vm-run/storage"
    ssh_proxy=${systemd}/lib/systemd/systemd-ssh-proxy

    die() { echo "vm-run: $*" >&2; exit 1; }

    usage() {
      cat >&2 <<'EOF'
    usage: vm-run <template> [-A] [-p DIR[:ro]]... [--cpus N] [--mem SIZE] [-- COMMAND...]
                                            run COMMAND (default: a login shell); each DIR
                                            appears at ${workMount}/<its name>, the session starts
                                            in the first; SIZE as QEMU's -m takes it (8G);
                                            -A forwards your SSH agent to this session;
                                            anything else made in ${workMount} is deleted with the VM
           vm-run attach [-A] <id> [-- COMMAND...]
                                            another session in a running VM
           vm-run mount [--ro] <id> DIR [NAME]   map DIR into a running VM at ${workMount}/NAME
           vm-run umount <id> NAME               unmap it
           vm-run ls                             VMs and their mapped directories
           vm-run stop <id>                      kill a VM
           vm-run templates                      template names
    EOF
      exit "''${1:-1}"
    }

    # ssh into instance dir $1, running the shell-quoted remote command $2;
    # further arguments are ssh options (`forward`, from agent_forwarding).
    guest_ssh() {
      local dir=$1 remote=$2 tty=-T
      shift 2
      if [ -t 0 ] && [ -t 1 ]; then tty=-t; fi
      # -F /dev/null: no host ssh config, so no SendEnv, agent or forwarding
      # unless the options ask for the agent.
      # The pty request carries TERM (RFC 4254 6.2), so it is set to a
      # common value rather than the host terminal's name.
      TERM=xterm-256color ssh -F /dev/null "$tty" \
        -i "$dir/key" -o IdentitiesOnly=yes \
        -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
        -o ProxyCommand="$ssh_proxy vsock/$(cat "$dir/cid") 22" -o ProxyUseFdpass=yes \
        "$@" ${guest.user}@vm "$remote"
    }

    # -A: set the caller's `forward` to the ssh options that forward the
    # caller's agent (SSH_AUTH_SOCK) to one session. Every process in the
    # guest can then ask it to sign while the session lasts; the agent
    # decides whether to (sshure asks in the terminal this runs in). Refused
    # without an agent socket, so a session never starts silently without
    # the agent it was asked to have.
    agent_forwarding() {
      [ -S "''${SSH_AUTH_SOCK:-}" ] || die "-A: no SSH agent socket (SSH_AUTH_SOCK)"
      forward=(-o "ForwardAgent=$SSH_AUTH_SOCK")
    }

    # The remote command of instance dir $1, which the guest user's shell
    # runs: start in the run's first mapped directory if it has one, then run
    # the remaining words (quoted with printf %q, which bash and zsh both
    # read) or a login shell.
    remote_command() {
      local dir=$1; shift
      # $SHELL is expanded by the guest's shell, not here.
      # shellcheck disable=SC2016
      local cmd='exec "$SHELL" -l'
      if [ "$#" -gt 0 ]; then cmd="exec $(printf '%q ' "$@")"; fi
      local first
      first=$(awk -F'\t' 'NR == 1 { print $1 }' "$dir/mounts")
      if [ -n "$first" ]; then cmd="cd $(printf '%q' "${workMount}/$first") && $cmd"; fi
      printf '%s' "$cmd"
    }

    # pid is pasta's, which leads the run's process group (QEMU included). The
    # directory outlives a reboot, after which that pid is another process's.
    instance_alive() {
      [ -f "$1/pid" ] && cmp -s "$1/boot-id" /proc/sys/kernel/random/boot_id &&
        kill -0 "$(cat "$1/pid")" 2>/dev/null
    }
    instance_kill() { kill -- "-$(cat "$1/pid")" 2>/dev/null || true; }

    # A name under ${workMount}: the given one or DIR's basename, which must be
    # usable as a single path component.
    mount_name() {
      local name=$1
      [[ $name =~ ^[A-Za-z0-9._-]+$ && $name != . && $name != .. ]] \
        || die "'$name' cannot be a name under ${workMount}; give one (letters, digits, . _ -)"
      printf '%s' "$name"
    }


    instance_dir() {
      local dir="$state_root/$1"
      [ -d "$dir" ] || die "no VM '$1' (see vm-run ls)"
      printf '%s' "$dir"
    }

    # Delete instance dir $1 once its VM is gone. The mapped directories are
    # mounted only inside the VM's mount namespace, so here their mount
    # points are empty; rmdir, rather than a recursive delete, makes sure no
    # mapped directory's files could ever be removed. Everything else in
    # `work` is what the guest made at the top of ${workMount} itself, not
    # in a mapped directory: it belongs to the run, which is ephemeral, and
    # goes with it. -xdev and --one-file-system: neither find nor rm crosses
    # into a filesystem mounted below.
    remove_instance_dir() {
      local dir=$1
      if [ -d "$dir/work" ]; then
        local name
        if [ -f "$dir/mounts" ]; then
          while IFS= read -r name; do
            # Absent when `umount` stopped between its rmdir and its record.
            [ -d "$dir/work/$name" ] || continue
            rmdir -- "$dir/work/$name" \
              || die "mapped directory $dir/work/$name is not empty; leaving $dir in place"
          done < <(awk -F'\t' '{ print $1 }' "$dir/mounts")
        fi
        # A directory the guest made read-only (a Go module cache) or
        # unreadable cannot be emptied until its owner has all rights again.
        # `;`, not `+`: changed before find goes into it.
        find "$dir/work" -xdev -type d ! -perm -u+rwx -exec chmod u+rwx -- {} \;
        rm -rf --one-file-system -- "$dir/work" \
          || die "could not delete what the guest left in $dir/work; leaving $dir in place"
      fi
      rm -rf --one-file-system -- "$dir"
    }

    # The EXIT trap of a run: stop its VM and delete its directory.
    run_dir=""
    cleanup_run() {
      if [ -n "$run_dir" ]; then
        if [ -f "$run_dir/pid" ]; then instance_kill "$run_dir"; wait 2>/dev/null || true; fi
        remove_instance_dir "$run_dir"
      fi
    }

    cmd_run() {
      local template=$1; shift
      local runner=''${runners[$template]:-}
      [ -n "$runner" ] || die "unknown template '$template' (have: ''${!runners[*]})"

      local cpus="" mem="" arg path mode name
      local -a mounts=() forward=()
      declare -A names=()
      while [ "$#" -gt 0 ]; do
        case $1 in
          -A) agent_forwarding; shift ;;
          -p) [ "$#" -ge 2 ] || usage; arg=$2; shift 2
            mode=rw
            if [[ $arg == *:ro ]]; then mode=ro; arg=''${arg%:ro}; fi
            path=$(realpath -e -- "$arg") || die "no such directory: $arg"
            [ -d "$path" ] || die "not a directory: $path"
            name=$(mount_name "$(basename "$path")")
            [ -z "''${names[$name]:-}" ] || die "two directories named '$name'; map one later with vm-run mount and a NAME"
            names[$name]=1
            mounts+=("$name"$'\t'"$mode"$'\t'"$path") ;;
          --cpus) [ "$#" -ge 2 ] || usage; cpus=$2; shift 2
            [[ $cpus =~ ^[1-9][0-9]*$ ]] || die "--cpus takes a positive number: $cpus" ;;
          --mem) [ "$#" -ge 2 ] || usage; mem=$2; shift 2
            [[ $mem =~ ^[1-9][0-9]*[MG]$ ]] || die "--mem takes a size such as 8G or 4096M: $mem" ;;
          --) shift; break ;;
          *) usage ;;
        esac
      done

      # pasta forwards DNS to the host's first nameserver.
      local resolver
      resolver=$(awk '$1 == "nameserver" { print $2; exit }' /etc/resolv.conf)
      [ -n "$resolver" ] || die "no nameserver in /etc/resolv.conf"

      # A random 32-bit CID; 0-2 are reserved, 2^32-1 is VMADDR_CID_ANY.
      local cid
      cid=$(( $(od -An -N4 -tu4 /dev/urandom) % 4294967292 + 3 ))
      local id="$template-$cid"
      run_dir="$state_root/$id"
      local dir=$run_dir
      # QEMU splits option values on commas (-chardev's path= and -fw_cfg's
      # file= name files in the run directory), and the runner splits its
      # extra arguments on whitespace.
      case $dir in *[,[:space:]]*) die "run directory path must not contain commas or whitespace: $dir" ;; esac
      mkdir -p "$state_root"
      mkdir -m 0700 "$dir" "$dir/work"
      echo "$cid" > "$dir/cid"
      : > "$dir/mounts"
      local entry
      for entry in "''${mounts[@]}"; do
        mkdir "$dir/work/''${entry%%$'\t'*}"
        printf '%s\n' "$entry" >> "$dir/mounts"
      done

      trap cleanup_run EXIT
      trap 'exit 130' INT TERM HUP

      ssh-keygen -q -t ed25519 -N "" -C "" -f "$dir/key"

      # Every run gets a seed directory; a template without seeds leaves
      # it empty, and its guest has no seed share to read it.
      local seed="$dir/seed"
      mkdir -m 0700 "$seed"
      run_seeds "$template" "$seed"

      # virtiofsd refuses a missing directory, so the storage is created
      # before the runner starts it.
      local storage=""
      if [ -n "''${storages[$template]:-}" ]; then
        storage="$storage_root/''${storages[$template]}"
        # -p: another run may create it at the same moment. Private, like
        # the logins it holds.
        (umask 077 && mkdir -p "$storage")
      fi

      # setsid: pasta leads a new process group, so killing the group stops
      # pasta, QEMU and the holder together.
      VM_RUN_DIR=$dir VM_RUN_CID=$cid VM_RUN_SEED=$seed VM_RUN_STORAGE=$storage \
        VM_RUN_CPUS=$cpus VM_RUN_MEM=$mem \
        setsid ${namespaces.enter} "$resolver" "$runner" \
        > "$dir/console.log" 2>&1 &
      cp /proc/sys/kernel/random/boot_id "$dir/boot-id"
      echo "$!" > "$dir/pid"

      # Boot takes 6-8 s (agent, forge and offline templates, host wall
      # clock on an x86_64 laptop). sshd answers early (its vsock socket
      # comes from systemd's generator), so wait for the boot itself to
      # finish: templates prepare the user's environment in boot services.
      # The 60 s cap is the owner's chosen margin over that measurement, not a
      # measured bound.
      # A boot that hangs is cut off by the guest's `timeout` (status 124).
      local deadline=$((SECONDS + 60)) left
      until
        left=$((deadline - SECONDS))
        guest_ssh "$dir" "timeout $((left > 0 ? left : 1)) systemctl is-system-running --wait >/dev/null; [ \$? -ne 124 ]" </dev/null >/dev/null 2>&1
      do
        if ! instance_alive "$dir"; then
          tail -n 20 "$dir/console.log" >&2
          die "VM exited during boot"
        fi
        if [ "$SECONDS" -ge "$deadline" ]; then
          tail -n 20 "$dir/console.log" >&2
          die "VM did not finish booting within 60 s"
        fi
        sleep 0.5
      done
      echo "vm-run: $id up" >&2
      # Templates report problems through units that fail at boot, so those
      # are listed here rather than left in the guest's journal.
      local failed
      failed=$(guest_ssh "$dir" 'systemctl --failed --no-legend --plain' </dev/null) ||
        die "could not list the guest's failed units"
      if [ -n "$failed" ]; then
        printf 'vm-run: failed in the guest (see journalctl -u <unit> there):\n%s\n' "$failed" >&2
      fi
      # Without its storage view the guest keeps its paths on its own
      # tmpfs, and nothing from the session would be kept.
      if [ -n "$storage" ]; then
        local view
        view=$(guest_ssh "$dir" 'if mountpoint -q ${guest.storageView}; then echo mounted; fi' </dev/null) ||
          die "could not check the guest's storage view"
        [ "$view" = mounted ] ||
          die "the storage view ${guest.storageView} is not mounted in the guest, so nothing would be kept; see the failed units above"
      fi

      local status=0
      guest_ssh "$dir" "$(remote_command "$dir" "$@")" "''${forward[@]}" || status=$?
      exit "$status"
    }

    cmd_attach() {
      local -a forward=()
      if [ "''${1:-}" = -A ]; then
        agent_forwarding
        shift
      fi
      [ "$#" -ge 1 ] || usage
      local dir; dir=$(instance_dir "$1"); shift
      instance_alive "$dir" || die "VM '$(basename "$dir")' is not running"
      if [ "''${1:-}" = "--" ]; then shift; fi
      guest_ssh "$dir" "$(remote_command "$dir" "$@")" "''${forward[@]}"
    }

    cmd_mount() {
      local mode=rw
      if [ "''${1:-}" = --ro ]; then mode=ro; shift; fi
      [ "$#" -ge 2 ] && [ "$#" -le 3 ] || usage
      local dir path name
      dir=$(instance_dir "$1")
      instance_alive "$dir" || die "VM '$(basename "$dir")' is not running"
      path=$(realpath -e -- "$2") || die "no such directory: $2"
      [ -d "$path" ] || die "not a directory: $path"
      name=$(mount_name "''${3:-$(basename "$path")}")
      ! awk -F'\t' -v n="$name" '$1 == n { found = 1 } END { exit !found }' "$dir/mounts" \
        || die "'$name' is already mapped in $(basename "$dir"); give another NAME"
      mkdir -- "$dir/work/$name"
      if ! ${namespaces.join} "$dir" ${namespaces.bind} "$mode" "$path" "$dir/work/$name"; then
        rmdir -- "$dir/work/$name"
        die "could not map $path"
      fi
      printf '%s\t%s\t%s\n' "$name" "$mode" "$path" >> "$dir/mounts"
      echo "vm-run: $path -> ${workMount}/$name ($mode)" >&2
    }

    cmd_umount() {
      [ "$#" -eq 2 ] || usage
      local dir name=$2
      dir=$(instance_dir "$1")
      instance_alive "$dir" || die "VM '$(basename "$dir")' is not running"
      awk -F'\t' -v n="$name" '$1 == n { found = 1 } END { exit !found }' "$dir/mounts" \
        || die "'$name' is not mapped in $(basename "$dir")"
      # A virtiofs server keeps open what the guest holds: the guest's own
      # mount of the directory (virtiofs announces each mapped directory as a
      # submount) and what it has looked up in it, which keeps the directory
      # busy. The guest unmounts it, failing while a guest process uses it,
      # and drops its clean caches to release the rest.
      local guest_path; guest_path=$(printf '%q' "${workMount}/$name")
      guest_ssh "$dir" "sudo sh -c 'if mountpoint -q $guest_path; then umount -R $guest_path; fi && sysctl -q vm.drop_caches=2'" </dev/null \
        || die "'$name' is in use in the guest (an open file or a working directory there)"
      # Inherited submounts are locked together in this user namespace:
      # detach the whole tree after the guest has released it.
      ${namespaces.join} "$dir" umount --lazy -- "$dir/work/$name" \
        || die "could not unmap '$name'"
      rmdir -- "$dir/work/$name"
      awk -F'\t' -v n="$name" '$1 != n' "$dir/mounts" > "$dir/mounts.new"
      mv -- "$dir/mounts.new" "$dir/mounts"
    }

    cmd_ls() {
      # One table: each VM's row (id, state) followed by its mapped
      # directories' rows (path in the guest, mode, host path). column pads
      # a VM row's state to the mode column's width; awk drops that padding.
      local dir
      for dir in "$state_root"/*/; do
        [ -d "$dir" ] || continue
        dir=''${dir%/}
        local state=running
        instance_alive "$dir" || state=stopped
        printf '%s\t%s\n' "$(basename "$dir")" "$state"
        if [ -f "$dir/mounts" ]; then
          awk -F'\t' '{ printf "  ${workMount}/%s\t%s\t%s\n", $1, $2, $3 }' "$dir/mounts"
        fi
      done | column -t -s $'\t' -o '  ' | awk '{ sub(/ +$/, ""); print }'
    }

    cmd_stop() {
      [ "$#" -eq 1 ] || usage
      local dir; dir=$(instance_dir "$1")
      if instance_alive "$dir"; then
        instance_kill "$dir"
        while instance_alive "$dir"; do sleep 0.2; done
      fi
      remove_instance_dir "$dir"
    }

    # VM ids with their state, all of them or (with $1 = running) only the
    # running ones.
    complete_ids() {
      local dir state
      for dir in "$state_root"/*/; do
        [ -d "$dir" ] || continue
        dir=''${dir%/}
        state=running
        instance_alive "$dir" || state=stopped
        if [ "$1" = all ] || [ "$state" = running ]; then
          printf '%s\t%s\n' "$(basename "$dir")" "$state"
        fi
      done
    }

    # `vm-run __complete WORD...`: WORD... are the words after `vm-run`, the
    # last one being typed (possibly empty). Prints one candidate per line as
    # value TAB description, or the single line @dirs where a directory goes,
    # or nothing where the word is free (a command, a NAME, a number).
    cmd_complete() {
      [ "$#" -ge 1 ] || return 0
      local -a w=("$@")
      local i=$(( $# - 1 ))
      if [ "$i" -eq 0 ]; then
        printf '%s\t%s\n' \
          ls "VMs and their mapped directories" \
          attach "another session in a running VM" \
          mount "map a directory into a running VM" \
          umount "unmap a directory" \
          stop "kill a VM" \
          templates "template names"
        printf '%s\n' "''${!runners[@]}" | sort | awk '{ print $0 "\tstart a VM from this template" }'
        return 0
      fi
      case ''${w[0]} in
        attach)
          local first=1
          if [ "''${w[1]}" = -A ]; then first=2; fi
          if [ "$i" -eq 1 ]; then printf '%s\t%s\n' -A "forward your SSH agent"; fi
          if [ "$i" -eq "$first" ]; then complete_ids running; fi ;;
        stop)
          if [ "$i" -eq 1 ]; then complete_ids all; fi ;;
        mount)
          local first=1
          if [ "''${w[1]}" = --ro ]; then first=2; fi
          if [ "$i" -eq 1 ]; then printf '%s\t%s\n' --ro "map read-only"; fi
          if [ "$i" -eq "$first" ]; then complete_ids running
          elif [ "$i" -eq $(( first + 1 )) ]; then echo @dirs
          fi ;;
        umount)
          if [ "$i" -eq 1 ]; then complete_ids running
          elif [ "$i" -eq 2 ] && [[ ''${w[1]} =~ ^[A-Za-z0-9._-]+$ ]] && [ -f "$state_root/''${w[1]}/mounts" ]; then
            awk -F'\t' '{ print $1 "\t" $3 }' "$state_root/''${w[1]}/mounts"
          fi ;;
        *)
          [ -n "''${runners[''${w[0]}]:-}" ] || return 0
          local j
          for (( j = 1; j < i; j++ )); do
            if [ "''${w[j]}" = -- ]; then return 0; fi
          done
          case ''${w[i-1]} in
            -p) echo @dirs ;;
            --cpus|--mem) ;;
            *) printf '%s\t%s\n' \
                 -A "forward your SSH agent" \
                 -p "map a directory (DIR or DIR:ro)" \
                 --cpus "number of vCPUs" \
                 --mem "memory, e.g. 8G" \
                 -- "the command to run" ;;
          esac ;;
      esac
    }

    [ "$#" -ge 1 ] || usage
    case $1 in
      -h|--help) usage 0 ;;
      ls) shift; cmd_ls ;;
      attach) shift; cmd_attach "$@" ;;
      mount) shift; cmd_mount "$@" ;;
      umount) shift; cmd_umount "$@" ;;
      stop) shift; cmd_stop "$@" ;;
      templates) printf '%s\n' "''${!runners[@]}" | sort ;;
      __complete) shift; cmd_complete "$@" ;;
      *) cmd_run "$@" ;;
    esac
  '';
})
