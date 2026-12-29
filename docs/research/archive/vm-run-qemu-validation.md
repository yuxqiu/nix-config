# QEMU vm-run validation

QEMU is the only selected backend. Its user network creates sockets inside
a private, filtered pasta namespace. The VMM and file servers run after a
nested UID drop, without capabilities to change the network filter. Live
work directories are bind-mounted only in the run's mount namespace.

The 2026-12-20 QEMU-only cleanup retained the IPv6 NDP fix, explicit DNS
forwarding, startup route snapshot, stable hostname/machine ID/MAC/CPU
policy, fresh SSH keys/CIDs and selected agent/forge storage.

Completed checks:

- Full disconnected dual-stack isolation suite: 40 guest TCP/UDP cases,
  twelve DNS/hostname checks, 36 VMM socket-namespace cases, inbound
  listeners and filter-administration denial. The accepted new-global-LAN
  route gap is reproduced separately.
- Two offline boots: health, stable identity/common CPU policy, loopback
  only, actual append/create denial and host-side file checks.
- Agent → forge → agent: two CPUs/3 GiB, kept markers and fresh overlays,
  forge host-store/copied database, Codex CLI startup, attach, live writable
  and read-only mounts, busy-unmount rejection and stop/exit cleanup.
- Both exact-two-GiB spellings fail explicitly and leave no instance PID.
  The earlier hang/corrupt initrd reproduces the known upstream
  [microvm.nix #171](https://github.com/microvm-nix/microvm.nix/issues/171)
  / [QEMU #3454](https://gitlab.com/qemu-project/qemu/-/issues/3454) issue.
  No memory rounding, ACPI disabling or fingerprint-changing machine swap.

The [QEMU network baseline](vm-run-qemu-network-baseline.json) contains five
samples recorded before this cleanup: IPv4 download median 7.03 Gbit/s
(range 6.82–7.21), IPv6 6.67 (6.26–7.24), with zero recorded TCP
retransmissions. No new throughput measurement is claimed by the cleanup.
[Full historical comparison](archive/vm-run-network-perf.md) is retained
as evidence, with obsolete commands clearly marked.

See [RUNBOOK](../RUNBOOK.md#validate-qemu-vm-run-on-cedrus) for current checks
and [the upstream reuse audit](vm-run-alternatives.md) for the source-based
assessment of standard NixOS QEMU and NixVirt/libvirt. No new VM foundation
or daemon was adopted without demonstrating compatible behavior and a
reduction in custom code.
