> Historical experiment, ended 2026-12-20. Cloud Hypervisor was removed after
> production snapshot `fc749b4`. Commands below describe that experiment and
> are obsolete; use [the current runbook](../../RUNBOOK.md) for QEMU checks.

# Resume the Cloud Hypervisor experiment on cedrus

The owner wants to know whether Cloud Hypervisor can replace QEMU for
`vm-run` without losing isolation, stable device identity or agent storage.
The KVM checks have now run on cedrus; see the
[results](vm-run-kvm-results.md). Offline comparison, storage, network
smoke checks for both backends and the cedrus build passed after two probe
fixes. Follow-up launch sizing now works. The wider isolation suite
found a shared-filter NDP bug; the requested IPv6 fix now passes end to end
on QEMU and CH. A separate rootless TAP prototype also passed its default
size matrix. The documented startup-route limitation remains; the owner
accepts stopping VMs before network changes and restarting afterward.
QEMU remains selected. Do not switch the system or migrate existing
logins.

Next actions:

1. Decide the CPU direction: the default Cloud Hypervisor profile exposes
   the host model, unlike the existing QEMU model. Version 55.0 supports
   experimental file profiles; none was added.
2. Finish verification of the approved normal TAP integration and backend
   extraction. Integrated TAP passed the disconnected suite at one CPU/2 GiB.
   QEMU/CH+passt regressions, cedrus build and isolated network-enabled
   agent/forge workflows (four-to-two CPU sizing included) now pass. See
   HANDOFF for paths. Local network measurements are complete; see [performance report](vm-run-network-perf.md). CH/TAP retransmissions and download stalls need diagnosis before migration.
   The owner also requested a [comparison of alternatives](../vm-run-alternatives.md).
3. Review the [completed local network cost comparison](vm-run-network-perf.md),
   then diagnose CH/TAP upload retransmissions and download stalls if pursuing CH. Keep the
   accepted stop-before-network-switch procedure; no watcher was requested. Do not
   probe private services or use real accounts without authorization.

## Bring the working tree

Use the existing checkout if possible. A fresh clone or a Git diff alone
will miss untracked files. The owner explicitly asked to **leave
`docs/research/` unstaged**, including the Nix expression. Run from the
flake root. The experiment reads its standalone expression with `--file`.

Keep the current edits to `modules/virtualization/vm-run/_launcher.nix`
and `modules/virtualization/vm-run/vm-run.nix` together with these files
in `docs/research/`:

- `vm-run-cloud-hypervisor.nix`
- `check-vm-run-cloud-hypervisor.sh`
- `check-vm-run-storage.sh`
- `check-vm-run-network.sh`

Read the vm-run sections of [the threat model](../../THREAT_MODEL.md),
[runbook](../../RUNBOOK.md) and [decisions](../../DECISIONS.md). Preserve
unrelated working changes, including the pre-existing edits to
`flake.lock` and `modules/cli/tldr.nix`. Check Git status on arrival.

## What already ran

The owner ran the earlier offline comparison on cedrus. All four launches
passed, two per backend in reverse order. These are means from that
successful comparison, before the new CPU probes.

| Measurement | QEMU | Cloud Hypervisor |
| --- | ---: | ---: |
| Standalone closure | 2158.00 MiB | 2101.86 MiB |
| VMM RSS at first command | 629.0 MiB | 514.8 MiB |
| Guest boot | 5.237 s | 3.842 s |
| First command | 5.866 s | 4.375 s |

Closure totals include the guest and dependencies. They do not predict
incremental disk savings on cedrus. RSS includes resident guest pages
and excludes helpers. Recheck costs with networking enabled before
drawing conclusions about the full system.

SSH, guest health, loopback-only networking and actual read-only mapping
checks passed. Bash `test -w` was misleading. Keep the append and create
attempts against disposable files and the host-side checks.

All four guests shared the same machine ID. QEMU accepted the SMBIOS UUID
argument but exposed no `product_uuid` in sysfs. Cloud Hypervisor exposed
a stable UUID. Keep the hostname, machine ID, configured UUID and MAC
stable. The owner relies on device-bound logins. Keep generating a new SSH
key pair and random vsock CID per launch.

Cloud Hypervisor uses a per-run Unix socket with systemd-ssh-proxy's
`vsock-mux` transport. This worked offline. The systemd-notify warning
is expected because the CID is supplied at launch. Readiness uses SSH.

## Reproduce the three KVM checks

Use cedrus or a matching x86-64 Linux host with the flake inputs, working
Nix, KVM, vhost-vsock for QEMU, TUN and unprivileged user namespaces.
Follow the repo's device and network authorization rules. Run these
separately, fix failures and rerun the affected check. These checks passed
on cedrus after the storage probe was corrected for stacked overlay mounts
and the network probe gained `nsenter --preserve-credentials`. The prior
session had no KVM and system file exhaustion; those blockers did not
affect the KVM run.

### 1. Compare CPU exposure

```bash
bash docs/research/check-vm-run-cloud-hypervisor.sh
```

Check the printed comparisons even if the script passes. QEMU selects
Skylake-Client-v4 or EPYC-v4 by vendor. Cloud Hypervisor currently uses
its default profile. Check the pinned binary's CPU controls before
proposing a profile. Matching Linux model names and flags alone cannot
establish full CPUID equivalence. Keep raw host identifiers out of logs.

### 2. Check agent and forge storage offline

```bash
bash docs/research/check-vm-run-storage.sh
```

The sequence is agent, forge, agent. Require the disposable Codex marker
to persist in both directions and each writable Nix overlay to start
fresh. Forge must see the read-only host store and the copied database.
Use the isolated test storage only. This does not establish that a
provider accepts an existing login. Ask before using any real account.

### 3. Check the separate networked guest

```bash
bash docs/research/check-vm-run-network.sh
```

The owner approved one disposable networked Cloud Hypervisor test.
`untrusted-ch` has no agent storage. The script tries HTTP to the
documentation address 192.0.2.1 and HTTPS to example.com. It checks the
namespace, guest address and an increase in the IPv4 reject counter.
The counter is aggregate. An increase alone cannot prove that every
destination class is blocked. Verify host, LAN, tailnet, DNS and IPv6
behavior separately using controlled fixtures before trusting workloads.
Do not probe real private services.

QEMU provides user-mode networking internally. The prototype uses
`passt` over a vhost-user socket inside the same filtered namespace.
Both use `pasta` outside it. The shared launcher now counts IPv4
rejections, so check the QEMU path for regressions too. The inner
`passt` maps guest RAM. This risk was accepted for the test only.

The open alternative is routed TAP inside the private namespace, keeping
outer `pasta`. This could avoid the inner process's access to guest RAM.
The normal launcher now supplies guest addressing, forwarding, NAT and
INPUT/FORWARD policy before the UID drop. OUTPUT and FORWARD share the
destination chain. Rootless operation and isolated workflows passed.

## Before recommending migration

Build-check cedrus following AGENTS.md. Check runtime CPU and memory
overrides with real guests; the prototype now supports both launch flags.
Report any remaining differences and failures, including the cost of the
network helper. Keep the installed templates on QEMU pending a decision.

## Current implementation follow-up

The owner approved private-namespace TAP setup before the UID drop and
one shared nft destination chain. Backend modules live under
`modules/virtualization/vm-run/_backends/`: QEMU arguments/CPU selection
and CH sizing/vsock/authentication. The standalone expression imports CH;
installed templates remain QEMU. The lab now supplies fixtures only.
Normal TAP integration passed its one-CPU/2 GiB matrix. No custom CPU
profile or replacement VM project has been adopted. Runtime/build verification and isolated network-enabled workflows passed.
Review the completed [local performance comparison](vm-run-network-perf.md)
and diagnose the remaining CH/TAP retransmissions and stalls; do not treat the source review
of alternatives as a measured replacement recommendation.
