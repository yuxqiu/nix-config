# vm-run libvirt prototype handoff

Current shared-manager results and the isolated migration candidate are in
[vm-run-management-design.md](../vm-run-management-design.md). This file records
the earlier private-daemon compatibility checkpoint; its commands target that
baseline, not the shared candidate.

Last updated: 2026-12-21 07:40 UTC

## Current state

The private rootless libvirt + QEMU prototype boots the existing x86 microvm
and passes the core offline, resource, ownership, isolation and agent/forge
workflow checks on cedrus. Production still uses the existing QEMU runner.
The owner approved sharing the private work mount with sandboxed helpers and
one common bind helper; that change is in `_launcher.nix` and passes both
runners' regressions. No activation, host libvirt service, standing privilege,
owner account access or Cloud Hypervisor restoration.

Research remains unstaged. The owner committed the earlier production cleanup
and guest extraction before this session. Current tracked changes are the
approved mount setup/helper and its threat-model explanation; no commit here.
Do not cross-build dracaena without approval.

## Implementation and fixes

- `_guest.nix` provides the same guest definition/settings to production and
  `docs/research/vm-run-libvirt.nix`. microvm.nix still builds guest artifacts
  and initializes volumes. Metadata contains a disk list, so forge's host
  store share does not force an undefined `microvm.storeDisk`.
- `vm-run-libvirt.py` uses libvirt 12.8.0/Python bindings, a private session
  daemon, schema-validated transient XML and AUTODESTROY. The daemon starts
  after the existing namespace/filter setup and UID/GID drop to 1000/100.
  Libvirt manages QEMU and virtiofsd. The existing launcher retains the
  destination filter, namespace holder, SSH/CLI and storage policy.
- Explicit `virtio-mmio` addresses resolve the PCI allocator error without a
  machine change or libvirt patch. Source inspection confirms automatic MMIO
  assignment is limited to ARM/RISC-V, while the generic builder accepts
  explicit MMIO addresses. The real guest tests establish this x86 path.
- A short domain name `vm` and XDG directories directly inside the run
  directory keep fixture monitor sockets below Linux's Unix socket limit.
  Very long run-directory paths remain an integration constraint; there is
  no general guarantee that every caller-selected cache path fits.
- `tini` reaps orphaned daemonized capability probes in pasta's PID namespace.
  Without an init, the Python PID 1 adopted unreaped probes and createXML
  stalled. Private configuration/state uses `cfg/`, `run/`, `cache/`, `data/`,
  with `domain.xml` and `daemon.log` in the run directory. Host D-Bus
  addresses point at nonexistent private sockets, preventing bus use and
  display-triggered session autolaunch.
- Managed virtiofsd uses its namespace sandbox and explicit caller ID maps.
  The work directory is a shared bind only inside the private VM mount
  namespace. virtiofsd converts its copied mounts to slave propagation;
  it receives live mounts/unmounts without sending changes back.
- The common bind helper prepares read-only binds at a private staging path,
  sets read-only there, and moves them into work. Remount flags do not
  propagate, so publishing a writable bind and remounting its final path
  would be unsafe. Private staging works with modern and legacy mount APIs;
  it does not rely on `LIBMOUNT_FORCE_MOUNT2=never`, which can still fall back.

## Verified results

| Check | Result |
| --- | --- |
| Two libvirt offline boots | Health, loopback-only guest, stable machine/product identity policy, non-host CPU name, real read-only append/create denial, unchanged host sentinel pass. |
| Libvirt launch resources and ownership | Three CPUs/3 GiB verified in the guest; guest writes owned by the host caller. |
| Libvirt lifecycle | Normal exit, explicit stop and killing the private client pass; pidfds confirm sampled run processes exit and run directories disappear. |
| Exact 2 GiB | Both `2G` and `2048M` reject explicitly with issue #171 and clean up. No rounding or machine/fingerprint change. |
| Disconnected isolation, libvirt and existing QEMU | Public IPv4/IPv6 controls, protected destination classes, TCP/UDP, DNS/HTTP, inbound denial and VMM nftables-capability denial pass. Accepted post-start global-LAN route gap reproduced. |
| Agent → forge → agent, both runners | Two CPUs/3 GiB, kept markers, fresh store overlays, forge read-only host store/copied DB, Nix/Codex startup, attach, live read-only mounts, busy unmount rejection, unmount, normal exit and stop cleanup pass. |
| Existing QEMU offline regression | Both identity/health/read-only boots pass after the common mount change. |
| Focused mount receiver | Modern and forced legacy APIs pass one-way propagation, locked read-only enforcement, writable file effects, unmount propagation and staging cleanup. |
| Native cedrus | Builds `/nix/store/7x37lsk8g8p57s3046c3kr30girf9ihx-nixos-system-pc-27.05.20261217.1e69be9`. Nothing activated. |

Formatting/Statix/Deadnix, bind-helper ShellCheck, fixture warning-level
ShellCheck, Python syntax and whitespace checks pass. The shell fixture's
single-quoted guest program intentionally expands in the guest (SC2016 at
info level). No disposable libvirt/fixture processes remain; existing host
VMs were neither stopped nor changed. Raw logs/strace in `/tmp` contain
identifiers and must not be published; this note summarizes sanitized results.

## Reproduce

From the flake root with host KVM and unprivileged namespaces available:

```bash
package=$(timeout 10m nix build --impure --no-link --print-out-paths \
  --file docs/research/vm-run-libvirt.nix offline)
timeout -k 10s 3m env VM_RUN_CHECK_PACKAGE="$package" \
  bash docs/research/check-vm-run-offline.sh
```

Build `isolation`, `workflows.agent` and `workflows.forge` from that same
expression, then follow the existing disconnected isolation/workflow commands
in RUNBOOK with those package paths. The fixture finds the correct QEMU by
cwd or its per-run fw_cfg public-key path, because libvirt changes QEMU's cwd.
The assertions for namespace ownership/capability denial are unchanged.

For the focused mount test, pass the built `vm-run-bind-directory` executable
referenced in any current launcher (also present in its store closure):

```bash
helper=$(nix-store --query --requisites "$package" | rg -- '-vm-run-bind-directory$')
test -x "$helper"
export VM_RUN_HOST_MOUNT=$(readlink /proc/self/ns/mnt)
timeout -k 10s 3m unshare --user --map-root-user --mount --propagation private \
  python3 -u docs/research/check-vm-run-mounts.py "$helper"
```

The fixture uses only disposable data and exits nonzero for any failed effect.

## Remaining integration gates

A final direct management probe opened the private Unix URI from the host,
listed the one active transient domain and verified its requested resources.
`destroy()` stopped the VM, but returned EOF instead of a successful RPC reply.
The lifecycle callback/CLI cleanup can tear down the private daemon before its
reply completes (`vm-run-libvirt.py` lifecycle/finally and `_launcher.nix`
cleanup_run). The run directory disappeared and the probe cleaned up. Treat
this as an unresolved lifecycle-ownership race; do not add a delay to hide it.
The earlier normal/stop/client-failure tests validate the existing launcher
operations, not successful external API teardown.

The owner asked whether the prototype uses one daemon for all VMs and whether
libvirt has benefits. Clarified that it currently uses one daemon per VM;
shared rootless management is the recommended investigation target. Libvirt's
standard lifecycle/device/helper APIs remain useful; retaining the old CLI
bookkeeping in this compatibility scaffold does not demonstrate their eventual
maintenance benefit. No shared-daemon integration/hook or production migration
has been approved or implemented from that clarification alone.

1. The XML renderer still needs parity for share cache modes, POSIX ACLs and
   custom helper arguments. Current tests prove the listed workflows, not
   every template option. Keep this renderer in research until those settings
   are honored or explicitly rejected and their behavior checked.
2. A private daemon per run preserves the current filtered-VMM boundary, but
   domains are reached through private socket URIs, not the caller's default
   `qemu:///session`. Do not move the daemon/VMM outside the filter to obtain
   a shared management view. Investigate shared management with per-VM isolation, including lifecycle
   ownership, before committing to private-domain discovery glue. No mechanism
   for shared-daemon per-VM isolation has been proven yet.
3. Demonstrate less local management code before replacing production.
   The research scaffold currently adds 156 Python/90 Nix lines while reusing
   the 638-line launcher; it has not removed its registry, namespace, SSH,
   storage or completion responsibilities. Those counts include fixture
   glue and are not a forecast for final production code. A migration should
   replace command/helper/lifecycle code rather than stack the scaffold on
   top. The prototype remains x86-only; cross-platform management policy is
   future work, not a passed compatibility claim.

## Primary sources checked

- [Libvirt session driver](https://libvirt.org/drvqemu.html),
  [managed virtiofs](https://libvirt.org/kbase/virtiofs.html),
  [domain XML](https://libvirt.org/formatdomain.html).
- Pinned libvirt 12.8.0 source: `src/qemu/qemu_domain_address.c`,
  `qemu_command.c`, `qemu_virtiofs.c`, `qemu_conf.c`, `qemu_postparse.c`,
  `src/conf/schemas/domaincommon.rng` and `docs/formatdomain.rst`.
- [virtiofsd 1.14 sandbox setup](https://gitlab.com/virtio-fs/virtiofsd/-/blob/v1.14.0/src/sandbox.rs):
  recursive slave propagation and sandbox root setup; installed help confirms
  submount announcements are enabled by default.
- [Linux mount namespaces](https://man7.org/linux/man-pages/man7/mount_namespaces.7.html):
  shared/slave propagation and locked flags in less privileged namespaces.
- [util-linux mount manual](https://github.com/util-linux/util-linux/blob/v2.42.4/sys-utils/mount.8.adoc):
  modern/legacy APIs and fallback despite the `never` environment setting.
  The detached read-only attach sequence was also checked with scoped strace.
