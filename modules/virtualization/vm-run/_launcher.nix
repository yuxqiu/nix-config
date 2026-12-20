# vm-run: start a throwaway microVM from a template, run one command in it,
# and discard the VM when the command exits.
#
#   vm-run <template> [-p DIR[:ro]]... [--cpus N] [--mem SIZE] [-- COMMAND...]
#                                         run COMMAND (default: a login shell)
#   vm-run attach <id> [-- COMMAND...]    another session in a running VM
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
# Network: QEMU's user-mode network turns guest connections into sockets of
# the QEMU process, and libslirp's only switches are all-or-nothing (QEMU
# 11.1 does not even pass on libslirp's disable_host_loopback). So QEMU runs
# in a network namespace of its own, made by pasta, whose nftables rules let
# its sockets reach the internet and nothing local: not the host's loopback
# services, the LAN the host is on when the VM starts, or the tailnet. The
# rules are made once, at start: a LAN the host joins while the VM runs is
# rejected only where a fixed non-public range covers it, so its global IPv6
# prefix is reachable. pasta forwards no host ports into the
# namespace (-T/-U none) and does not map its gateway to the host
# (--no-map-gw); DNS reaches the host's resolver only through pasta's DNS
# forwarding at `guest.dns`. QEMU itself runs in a nested user namespace as an
# unprivileged uid, so it holds no capability over that namespace's rules or
# mounts. The nested namespace maps the caller's uid to the guest user's uid,
# so mapped files belong to the guest user whatever the host uid is.
#
# Mapped directories: the guest gets one directory, the run's `work`, over
# virtiofs, and mounts it at `workMount`. Mapping a directory bind-mounts it
# onto `work/<name>` inside QEMU's private mount namespace, where virtiofsd
# also runs, at start or later: virtiofsd opens paths when the guest looks
# them up, so a later mapping shows up in a running guest. The host never
# sees these mounts. A helper process (argv[0] "vm-run-holder:<run dir>")
# stays in that mount namespace and its user namespace, the one that may
# change the mounts, so that `vm-run mount`/`umount` can enter it with
# nsenter.
#
# Each run gets a fresh SSH key and a random vsock CID, kept with the pid, the
# console log and any disk images the template declares in
# $XDG_CACHE_HOME/vm-run/<id>, which is removed when the run ends. That
# directory must be on disk, not tmpfs: disk images grow there.
#
# The runners take their per-run values from the environment (the guest's
# `microvm.extraArgsScript`, set up by the vm-run Home Manager module):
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
  writeShellScript,
  bash,
  coreutils,
  findutils,
  gawk,
  iproute2,
  nftables,
  openssh,
  passt,
  procps,
  systemd,
  util-linux,
  # The values the launcher and every guest share (vm-run.nix's `guest`).
  guest,
  # Template name -> { runner (the program that starts the VM: its
  # share servers, then microvm.nix's runner); seeds (a list of programs);
  # storage (a directory name, or null); hypervisor; tap (null or the
  # interface's name and build-time multiQueue flag) }.
  templates,
}:
let
  inherit (guest) workMount;

  nonPublic = import ../../../lib/non-public-addresses.nix;

  # 198.18.0.0/15 is IANA's benchmarking range, not a LAN. Xray's FakeDNS on
  # cedrus (proxy specialisation) answers every lookup with an address from
  # it, so rejecting it would cut guests off whenever that proxy is on.
  rejectedIpv4 = lib.remove "198.18.0.0/15" nonPublic.ipv4;

  # Run by pasta as root of the new user and network namespace: install the
  # egress rules, then continue in a private mount namespace.
  # Rejected: the non-public address ranges, and the destination of every
  # route but the default one. pasta copies the host's routes for its
  # outbound interface (--config-net), so those are the prefixes on the
  # host's link and the networks reached through LAN gateways; on-link IPv6
  # prefixes are global, so LAN devices have public addresses in them that
  # no fixed range covers.
  #
  # Each route of `ip route show` starts with its destination, "default",
  # or, for a multipath route, continues on lines starting with "nexthop".
  # Any other line (a route type such as "unreachable") is a route this
  # filter does not know how to read, so the start fails.
  inNamespace = writeShellScript "vm-run-in-namespace" ''
    set -euo pipefail
    # An nft rule rejecting the destination of each non-default route of
    # `ip -$1 route show`, matched as nft's $2 (ip or ip6) daddr.
    route_rejects() {
      ${iproute2}/bin/ip -"$1" route show | ${gawk}/bin/awk -v family="$2" '
        $1 == "default" || $1 == "nexthop" { next }
        $1 ~ /^[0-9A-Fa-f.:]+(\/[0-9]+)?$/ { print "add rule inet vm_run destinations " family " daddr " $1 " reject"; next }
        { print "vm-run: cannot read route: " $0 > "/dev/stderr"; exit 1 }'
    }
    {
      ${coreutils}/bin/cat <<'EOF'
    table inet vm_run {
      chain destinations {
        ip daddr ${guest.dns} meta l4proto { tcp, udp } th dport 53 accept
        ip daddr { ${lib.concatStringsSep ", " rejectedIpv4} } counter reject
        ip6 daddr { ${lib.concatStringsSep ", " nonPublic.ipv6} } reject
      }
      chain output {
        type filter hook output priority filter; policy accept;
        oifname "lo" accept
        # RFC 4861 sections 7.1.1-7.1.2: link-layer neighbor discovery
        # uses hop limit 255, including destinations rejected below.
        ip6 hoplimit 255 icmpv6 type { nd-neighbor-solicit, nd-neighbor-advert } accept
        jump destinations
      }
    }
    EOF
      route_rejects 4 ip
      route_rejects 6 ip6
    } | ${nftables}/bin/nft -f -

    # An owned persistent TAP can be opened after the nested UID drop.
    # Both socket and forwarded traffic use the same destination policy.
    setup_tap() {
      local name=$1 multi_queue=$2
      local -a flags=()
      if [[ $multi_queue == yes && ''${VM_RUN_CPUS:-} != 1 ]]; then
        flags+=(multi_queue)
      fi
      ${iproute2}/bin/ip tuntap add dev "$name" mode tap user 0 "''${flags[@]}" vnet_hdr
      ${iproute2}/bin/ip address add ${guest.network.ipv4.gateway}/${toString guest.network.ipv4.prefixLength} dev "$name"
      ${iproute2}/bin/ip -6 address add ${guest.network.ipv6.gateway}/${toString guest.network.ipv6.prefixLength} dev "$name" nodad
      ${iproute2}/bin/ip link set "$name" up
      ${procps}/bin/sysctl -qw net.ipv4.ip_forward=1 net.ipv6.conf.all.forwarding=1
      ${nftables}/bin/nft -f - <<EOF
    add chain inet vm_run input { type filter hook input priority filter; policy accept; }
    add rule inet vm_run input iifname "$name" ip6 hoplimit 255 icmpv6 type { nd-neighbor-solicit, nd-neighbor-advert } accept
    add rule inet vm_run input iifname "$name" counter drop
    add chain inet vm_run forward { type filter hook forward priority filter; policy drop; }
    add rule inet vm_run forward iifname "$name" jump destinations
    add rule inet vm_run forward iifname "$name" accept
    add rule inet vm_run forward oifname "$name" ct state { established, related } accept
    add chain inet vm_run postrouting { type nat hook postrouting priority srcnat; policy accept; }
    add rule inet vm_run postrouting iifname "$name" masquerade
    EOF
    }
    case $1 in
      ${lib.concatStrings (
        lib.mapAttrsToList (
          name: template:
          lib.optionalString (template.tap != null) ''
            ${lib.escapeShellArg name}) setup_tap ${lib.escapeShellArg template.tap.name} ${
              if template.tap.multiQueue then "yes" else "no"
            } ;;
          ''
        ) templates
      )}
    esac
    shift
    exec ${util-linux}/bin/unshare --mount --propagation private -- ${inMountNamespace} "$@"
  '';

  # Still root of pasta's user namespace, now in QEMU's mount namespace: map
  # the directories given at start, leave the holder behind, and start the
  # runner as the unprivileged guest uid.
  inMountNamespace = writeShellScript "vm-run-in-mount-namespace" ''
    set -eu
    runner=$1
    while IFS=$'\t' read -r name mode path; do
      ${util-linux}/bin/mount --bind -- "$path" "$VM_RUN_DIR/work/$name"
      if [ "$mode" = ro ]; then
        ${util-linux}/bin/mount -o remount,bind,ro -- "$VM_RUN_DIR/work/$name"
      fi
    done < "$VM_RUN_DIR/mounts"
    # bash, not sleep: coreutils is one multi-call binary that picks the
    # program by argv[0], so a renamed sleep would not run.
    ( exec -a "vm-run-holder:$VM_RUN_DIR" ${bash}/bin/bash -c 'while :; do ${coreutils}/bin/sleep 3600; done' ) &
    cd "$VM_RUN_DIR"
    exec ${util-linux}/bin/unshare --user --map-user=${toString guest.uid} --map-group=${toString guest.gid} \
      -- "$runner"
  '';
in
callPackage ../../../lib/completion { } (writeShellApplication {
  name = "vm-run";
  runtimeInputs = [
    coreutils
    findutils
    gawk
    openssh
    passt
    procps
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
    declare -A hypervisors=(
      ${lib.concatStrings (
        lib.mapAttrsToList (name: t: "[${lib.escapeShellArg name}]=${t.hypervisor}\n") templates
      )}
    )
    ssh_proxy=${systemd}/lib/systemd/systemd-ssh-proxy

    die() { echo "vm-run: $*" >&2; exit 1; }

    usage() {
      cat >&2 <<'EOF'
    usage: vm-run <template> [-p DIR[:ro]]... [--cpus N] [--mem SIZE] [-- COMMAND...]
                                            run COMMAND (default: a login shell); each DIR
                                            appears at ${workMount}/<its name>, the session starts
                                            in the first; SIZE as QEMU's -m takes it (8G)
           vm-run attach <id> [-- COMMAND...]    another session in a running VM
           vm-run mount [--ro] <id> DIR [NAME]   map DIR into a running VM at ${workMount}/NAME
           vm-run umount <id> NAME               unmap it
           vm-run ls                             VMs and their mapped directories
           vm-run stop <id>                      kill a VM
           vm-run templates                      template names
    EOF
      exit "''${1:-1}"
    }

    # ssh into instance dir $1, running the shell-quoted remote command $2.
    guest_ssh() {
      local dir=$1 remote=$2 tty=-T
      local proxy
      if [[ -d "$dir/auth" ]]; then
        # systemd-ssh-proxy sends CONNECT to Cloud Hypervisor's Unix socket.
        # Expand the path in the proxy shell so it stays a single argument.
        proxy="$ssh_proxy vsock-mux/\"\$VM_RUN_SOCKET\" 22"
      else
        proxy="$ssh_proxy vsock/$(cat "$dir/cid") 22"
      fi
      if [ -t 0 ] && [ -t 1 ]; then tty=-t; fi
      # -F /dev/null: no host ssh config, so no SendEnv, agent or forwarding.
      # The pty request carries TERM (RFC 4254 6.2), so it is set to a
      # common value rather than the host terminal's name.
      VM_RUN_SOCKET="$dir/guest.vsock" TERM=xterm-256color ssh -F /dev/null "$tty" \
        -i "$dir/key" -o IdentitiesOnly=yes \
        -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
        -o ProxyCommand="$proxy" -o ProxyUseFdpass=yes \
        ${guest.user}@vm "$remote"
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

    # pid is pasta's, which leads the run's process group (QEMU included).
    instance_alive() { [ -f "$1/pid" ] && kill -0 "$(cat "$1/pid")" 2>/dev/null; }
    instance_kill() { kill -- "-$(cat "$1/pid")" 2>/dev/null || true; }

    # The holder of instance dir $1 (see the top of this file).
    holder_pid() {
      local pid
      for pid in $(pgrep -f -- "^vm-run-holder:"); do
        if [ "$(tr '\0' '\n' < "/proc/$pid/cmdline" 2>/dev/null | head -n 1)" = "vm-run-holder:$1" ]; then
          printf '%s' "$pid"
          return 0
        fi
      done
      die "no mount helper for $(basename "$1"); is it running?"
    }

    # Run a command in instance dir $1's mount namespace, as root of its user
    # namespace.
    in_mount_namespace() {
      # `|| exit`: callers run this in `if`, where errexit is off.
      local holder; holder=$(holder_pid "$1") || exit 1; shift
      nsenter -t "$holder" -U -m --preserve-credentials -- "$@"
    }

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
    # mapped directory's files could ever be removed.
    remove_instance_dir() {
      local dir=$1
      if [ -d "$dir/work" ]; then
        # find, not a glob: names may start with a dot (-p ~/.dotfiles).
        find "$dir/work" -mindepth 1 -maxdepth 1 -exec rmdir -- {} + \
          || die "a mount point in $dir/work is not empty; leaving $dir in place"
        rmdir -- "$dir/work"
      fi
      rm -rf -- "$dir"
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
      local -a mounts=()
      declare -A names=()
      while [ "$#" -gt 0 ]; do
        case $1 in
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

      local hypervisor=''${hypervisors[$template]}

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
      if [[ $hypervisor == cloud-hypervisor ]]; then
        mkdir "$dir/auth"
        cp "$dir/key.pub" "$dir/auth/authorized_keys"
      fi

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
        setsid pasta --config-net --quiet --no-map-gw \
          -t none -u none -T none -U none \
          --dns-forward ${guest.dns} --dns-host "$resolver" \
          -- ${inNamespace} "$template" "$runner" \
        > "$dir/console.log" 2>&1 &
      echo "$!" > "$dir/pid"

      # Boot takes 6-8 s (agent, forge and offline templates, host wall
      # clock on an x86_64 laptop). sshd answers early (its vsock socket
      # comes from systemd's generator), so wait for the boot itself to
      # finish: templates prepare the user's environment in boot services.
      # The 60 s cap is the owner's chosen margin over that measurement, not a
      # measured bound.
      local tries=0
      until guest_ssh "$dir" 'systemctl is-system-running --wait >/dev/null; true' </dev/null >/dev/null 2>&1; do
        if ! instance_alive "$dir"; then
          tail -n 20 "$dir/console.log" >&2
          die "VM exited during boot"
        fi
        tries=$((tries + 1))
        if [ "$tries" -ge 120 ]; then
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
      guest_ssh "$dir" "$(remote_command "$dir" "$@")" || status=$?
      exit "$status"
    }

    cmd_attach() {
      [ "$#" -ge 1 ] || usage
      local dir; dir=$(instance_dir "$1"); shift
      instance_alive "$dir" || die "VM '$(basename "$dir")' is not running"
      if [ "''${1:-}" = "--" ]; then shift; fi
      guest_ssh "$dir" "$(remote_command "$dir" "$@")"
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
      if ! in_mount_namespace "$dir" mount --bind -- "$path" "$dir/work/$name"; then
        rmdir -- "$dir/work/$name"
        die "could not map $path"
      fi
      if [ "$mode" = ro ]; then
        in_mount_namespace "$dir" mount -o remount,bind,ro -- "$dir/work/$name"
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
      guest_ssh "$dir" "sudo sh -c 'if mountpoint -q $guest_path; then umount $guest_path; fi && sysctl -q vm.drop_caches=2'" </dev/null \
        || die "'$name' is in use in the guest (an open file or a working directory there)"
      in_mount_namespace "$dir" umount -- "$dir/work/$name" \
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
          if [ "$i" -eq 1 ]; then complete_ids running; fi ;;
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
