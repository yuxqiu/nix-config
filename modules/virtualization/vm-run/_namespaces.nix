# The namespaces a vm-run VM runs in: made at start (`enter`), joined later
# to change mapped directories (`join`), and the one rule for mapping a
# directory (`bind`).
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
# change the mounts, so that `join` can enter it with nsenter.
{
  lib,
  writeShellApplication,
  writeShellScript,
  bash,
  coreutils,
  gawk,
  iproute2,
  nftables,
  passt,
  procps,
  util-linux,
  # The values the launcher and every guest share (vm-run.nix's `guest`).
  guest,
}:
let
  nonPublic = import ../../../lib/non-public-addresses.nix;

  # 198.18.0.0/15 is IANA's benchmarking range, not a LAN. Xray's FakeDNS on
  # cedrus (proxy specialisation) answers every lookup with an address from
  # it, so rejecting it would cut guests off whenever that proxy is on.
  rejectedIpv4 = lib.remove "198.18.0.0/15" nonPublic.ipv4;

  # bind MODE SOURCE TARGET: map directory SOURCE onto TARGET (in the run
  # directory's `work`), read-only when MODE is ro. Run as root of the run's
  # user namespace, in its mount namespace. A read-only mapping is made
  # read-only on a staging point in the run directory and only then moved
  # onto TARGET, so a running guest never sees it writable. Include submounts:
  # mount(2) rejects a nonrecursive bind with locked, inherited submounts in
  # an unprivileged namespace (e.g. the kept directories under a tmpfs home).
  bind = writeShellScript "vm-run-bind" ''
    set -euo pipefail
    mode=$1 source=$2 target=$3
    if [ "$mode" = rw ]; then
      exec ${util-linux}/bin/mount --rbind -- "$source" "$target"
    fi
    run_dir=$(${coreutils}/bin/dirname "$(${coreutils}/bin/dirname "$target")")
    staging=$(${coreutils}/bin/mktemp -d -- "$run_dir/bind.XXXXXXXX")
    cleanup() {
      if ${util-linux}/bin/mountpoint -q -- "$staging"; then
        ${util-linux}/bin/umount --lazy -- "$staging"
      fi
      ${coreutils}/bin/rmdir -- "$staging"
    }
    trap cleanup EXIT
    ${util-linux}/bin/mount --rbind -o ro=recursive -- "$source" "$staging"
    # mount(8) can fall back to the old API, which ignores `recursive`.
    # Fail before publishing if any submount is still writable.
    if ! ${util-linux}/bin/findmnt --submounts --mountpoint "$staging" --noheadings --raw --output VFS-OPTIONS \
      | ${gawk}/bin/awk '$0 !~ /(^|,)ro(,|$)/ { bad = 1 } END { exit (NR == 0 || bad) }'; then
      echo "vm-run: could not make every mapped filesystem read-only" >&2
      exit 1
    fi
    ${util-linux}/bin/mount --move -- "$staging" "$target"
  '';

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
  inNetworkNamespace = writeShellScript "vm-run-in-namespace" ''
    set -euo pipefail
    # An nft rule rejecting the destination of each non-default route of
    # `ip -$1 route show`, matched as nft's $2 (ip or ip6) daddr.
    route_rejects() {
      ${iproute2}/bin/ip -"$1" route show | ${gawk}/bin/awk -v family="$2" '
        $1 == "default" || $1 == "nexthop" { next }
        $1 ~ /^[0-9A-Fa-f.:]+(\/[0-9]+)?$/ { print "add rule inet vm_run output " family " daddr " $1 " reject"; next }
        { print "vm-run: cannot read route: " $0 > "/dev/stderr"; exit 1 }'
    }
    {
      ${coreutils}/bin/cat <<'EOF'
    table inet vm_run {
      chain output {
        type filter hook output priority filter; policy accept;
        oifname "lo" accept
        # RFC 4861 sections 7.1.1-7.1.2: link-layer neighbor discovery
        # uses hop limit 255, including destinations rejected below.
        ip6 hoplimit 255 icmpv6 type { nd-neighbor-solicit, nd-neighbor-advert } accept
        ip daddr ${guest.dns} meta l4proto { tcp, udp } th dport 53 accept
        ip daddr { ${lib.concatStringsSep ", " rejectedIpv4} } counter reject
        ip6 daddr { ${lib.concatStringsSep ", " nonPublic.ipv6} } reject
      }
    }
    EOF
      route_rejects 4 ip
      route_rejects 6 ip6
    } | ${nftables}/bin/nft -f -

    exec ${util-linux}/bin/unshare --mount --propagation private -- ${inMountNamespace} "$@"
  '';

  # Still root of pasta's user namespace, now in QEMU's mount namespace: map
  # the directories given at start, leave the holder behind, and start the
  # runner as the unprivileged guest uid.
  inMountNamespace = writeShellScript "vm-run-in-mount-namespace" ''
    set -eu
    runner=$1
    while IFS=$'\t' read -r name mode path; do
      ${bind} "$mode" "$path" "$VM_RUN_DIR/work/$name"
    done < "$VM_RUN_DIR/mounts"
    # bash, not sleep: coreutils is one multi-call binary that picks the
    # program by argv[0], so a renamed sleep would not run.
    ( exec -a "vm-run-holder:$VM_RUN_DIR" ${bash}/bin/bash -c 'while :; do ${coreutils}/bin/sleep 3600; done' ) &
    cd "$VM_RUN_DIR"
    exec ${util-linux}/bin/unshare --user --map-user=${toString guest.uid} --map-group=${toString guest.gid} \
      -- "$runner"
  '';
in
{
  inherit bind;

  # enter RESOLVER RUNNER: start RUNNER in new namespaces, with DNS
  # forwarded to the host's RESOLVER. Reads VM_RUN_DIR (its `mounts` lists
  # the directories mapped at start); the runner reads the other VM_RUN_*
  # values. Its pid stays pasta's.
  enter = writeShellScript "vm-run-enter" ''
    set -eu
    resolver=$1 runner=$2
    exec ${lib.getExe' passt "pasta"} --config-net --quiet --no-map-gw \
      -t none -u none -T none -U none \
      --dns-forward ${guest.dns} --dns-host "$resolver" \
      -- ${inNetworkNamespace} "$runner"
  '';

  # join RUN_DIR COMMAND...: run COMMAND in the run's mount and PID
  # namespaces, as root of its user namespace, through the run's holder.
  # pasta makes the PID namespace, and /proc in the mount namespace is that
  # one's: from outside it /proc/self is missing, and `umount --lazy` and
  # findmnt cannot read the mounts.
  join = lib.getExe (writeShellApplication {
    name = "vm-run-join";
    runtimeInputs = [
      coreutils
      procps
      util-linux
    ];
    text = ''
      dir=$1; shift
      for pid in $(pgrep -f -- "^vm-run-holder:"); do
        if [ "$(tr '\0' '\n' < "/proc/$pid/cmdline" 2>/dev/null | head -n 1)" = "vm-run-holder:$dir" ]; then
          exec nsenter -t "$pid" -U -m -p --preserve-credentials -- "$@"
        fi
      done
      echo "vm-run: no mount helper for $(basename "$dir"); is it running?" >&2
      exit 1
    '';
  });
}
