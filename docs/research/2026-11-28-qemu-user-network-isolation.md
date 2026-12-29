# Internet-only networking for unprivileged QEMU guests

Research date: 2026-11-28. The question: can a microVM started by an ordinary user (no root, no host network config) reach the internet but nothing local — not the host's loopback services, the LAN, or the tailnet? Setup: cedrus, QEMU 11.1.2 with libslirp 4.9.7 (nixpkgs `619c39f`), passt/pasta 2026_07_16.090d739, kernel 6.18, systemd 262.

**Bottom line: QEMU's built-in user-mode network cannot do it, and a user-level cgroup filter cannot either. What works without root is to run QEMU inside a network namespace made by pasta and filter that namespace's egress with nftables, as root of the namespace's own user namespace.** That is what `packages/vm-run.nix` does.

## Why QEMU's user-mode network cannot

- QEMU's user network (libslirp) turns each guest connection into a socket of the QEMU process, so the guest can reach whatever the user can.
- The guest-side host address (10.0.2.2) is translated to the host's 127.0.0.1 ([libslirp `socket.c` outbound address translation @v4.9.7](https://gitlab.freedesktop.org/slirp/libslirp/-/blob/v4.9.7/src/socket.c#L990-L997)). Checked here: from a guest, 10.0.2.2:631 (CUPS) and other host loopback ports answered.
- libslirp has a switch for exactly this, `disable_host_loopback` ("Prohibit connecting to 127.0.0.1:*", [`libslirp.h` L211-L212](https://gitlab.freedesktop.org/slirp/libslirp/-/blob/v4.9.7/src/libslirp.h#L211-L212)), but QEMU never sets it: `net_slirp_init` fills `SlirpConfig` field by field and `disable_host_loopback` is not among them ([`net/slirp.c` L645-L666 @v11.1.2](https://gitlab.com/qemu-project/qemu/-/blob/v11.1.2/net/slirp.c#L645-L666)). Even if it did, LAN and tailnet addresses would stay reachable: libslirp has no destination filter.
- The only other knob is `restrict=on` ("isolate the guest from the host", [`qapi/net.json` L310](https://gitlab.com/qemu-project/qemu/-/blob/v11.1.2/qapi/net.json#L310)), which drops every guest-initiated connection except `guestfwd` ones ([`tcp_input.c` L383-L392](https://gitlab.freedesktop.org/slirp/libslirp/-/blob/v4.9.7/src/tcp_input.c#L383-L392)). That gives all or nothing; internet access would then need a proxy behind a `guestfwd`.
- passt (QEMU's `-netdev passt`) has `--no-map-gw` ("Don't map gateway address to host"), which closes the loopback mapping, but it also has no destination filter, so the LAN and tailnet stay reachable (`passt --help`, 2026_07_16).

## Why a user-level cgroup filter cannot

`IPAddressDeny=` is a cgroup BPF filter. Checked here: `systemd-run --user -p IPAddressDeny=localhost -p IPAddressDeny=10.0.0.0/8` still reached 127.0.0.1:631 and the internet, so the user manager does not apply it. A system unit could, but that needs root and a polkit grant.

## What works: a pasta namespace with its own nftables

`pasta --config-net` runs a command in a new user and network namespace whose traffic pasta carries out through ordinary sockets of its own. Inside, the command is root of that user namespace and so may load nftables rules for that network namespace only. Checked here, with a host listener on 0.0.0.0:18080:

| Destination (from the namespace) | pasta defaults | `--no-map-gw -T none -U none -t none -u none` | plus nftables rules |
|---|---|---|---|
| 1.1.1.1:443 | open | open | open |
| host loopback (127.0.0.1:18080) | **open** (pasta forwards host loopback ports in by default, `-T auto`) | blocked | blocked |
| pasta gateway (LAN router address) | blocked | blocked | blocked |
| host LAN address | blocked (the namespace has its own copy of the address) | blocked | blocked |
| host tailnet address (100.64.0.0/10) | open | **open** | blocked |
| DNS via `--dns-forward 169.254.1.1 --dns-host <host resolver>` | – | works | works (rule allows only that address, port 53) |

QEMU then runs inside the namespace with its user-mode network, whose 10.0.2.2 now leads to the namespace's empty loopback. Also checked:

- vsock is not tied to network namespaces: the host's `ssh vsock/<cid>` reaches the guest inside the namespace.
- QEMU runs in a nested user namespace mapping its uid to 1000: its effective capabilities are 0, and the nested namespace does not own the network namespace, so a compromised QEMU cannot change the rules.
- With that mapping, 9p (`security_model=none`) shows the project's files as uid 1000 in the guest, and files the guest creates belong to the host user.
- Killing pasta's process group (`setsid`) stops pasta and QEMU together.

Not covered: an address the host reaches through NAT64 (`64:ff9b::/96`) is not in the rule set, and if the host itself has a public IPv4 or IPv6 address that the namespace does not copy, a service listening on it would be reachable [unverified: pasta copies the host's addresses into the namespace, which makes them local there].

## Rejected

| Option | Why not |
|---|---|
| QEMU user network as is | Reaches host loopback services, LAN, tailnet (checked). |
| passt `--no-map-gw` alone | LAN and tailnet still reachable; no destination filter. |
| `restrict=on` + `guestfwd` to a filtering proxy | Only proxied protocols work; every tool must honour the proxy. |
| System bridge/tap + host nftables (EmergentMind's design), or passt as a dedicated uid with `meta skuid` rules | Needs root config, a polkit grant for per-run units, and fixed addresses; the namespace approach reaches the same result unprivileged. |
| User-level `IPAddressDeny=` | Not applied in the user manager (checked). |
