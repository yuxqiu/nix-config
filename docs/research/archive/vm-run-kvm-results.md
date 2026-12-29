> Historical experiment, ended 2026-12-20. Cloud Hypervisor was removed after
> production snapshot `fc749b4`. Commands below describe that experiment and
> are obsolete; use [the current runbook](../../RUNBOOK.md) for QEMU checks.

# Cloud Hypervisor KVM results

Measured on cedrus, x86-64 Linux, 2026-12-20 UTC. No configuration was
applied. QEMU remains selected. Research files stay unstaged.

## Offline comparison

`bash docs/research/check-vm-run-cloud-hypervisor.sh` exited zero. Two
launches per backend, in QEMU / Cloud Hypervisor / Cloud Hypervisor / QEMU
order. Builds are excluded from timings.

| Measurement | QEMU | Cloud Hypervisor |
| --- | ---: | ---: |
| Standalone closure | 2158.00 MiB | 2101.86 MiB |
| First command, runs | 6.293 / 6.845 s | 4.934 / 4.482 s |
| First command, mean | 6.569 s | 4.708 s |
| Guest boot, runs | 5.530 / 6.148 s | 4.405 / 3.948 s |
| VMM RSS, runs | 644028 / 629724 KiB | 518652 / 520852 KiB |
| VMM RSS, mean | 621.95 MiB | 507.57 MiB |

All four guests passed SSH, system health, loopback-only networking,
attempted append/create against a read-only mapping, host-side unchanged
file checks, and a shared machine ID. Only Cloud Hypervisor exposed a
product UUID, stable across its launches. Model names and flags were stable
within each backend; the comparison of model name plus flags differed
across backends. Cloud Hypervisor's model name matched the host's; QEMU's
did not. Raw CPU details and identity values are omitted.

These are two samples per backend, not a workload benchmark. Closure
totals include shared dependencies; RSS includes resident guest RAM and
excludes helpers. Networking costs are not represented.

## CPU controls

Checked the pinned Cloud Hypervisor 55.0 binary's `--help`, nixpkgs's
`pkgs/by-name/cl/cloud-hypervisor/package.nix`, microvm.nix's
`lib/runners/cloud-hypervisor.nix`, and the upstream
[v55.0 CPU documentation](https://github.com/cloud-hypervisor/cloud-hypervisor/blob/v55.0/docs/cpu.md#profile).
Cloud Hypervisor does support overriding CPU information. The default
profile is `host`. A JSON file profile is available on x86-64
KVM, but experimental; it describes CPUID and MSR adjustments and validates
requirements against the host. There is no QEMU-style named CPU model in
the documented CLI. Experimental CPUID overrides also exist; they do not
validate host support or keep related leaves/MSRs consistent. No custom
profile or overrides were added. Linux model names and flags do not prove
full CPUID equivalence. A model-name-only replacement can override CPUID
leaves `0x80000002` through `0x80000004`: Linux reads its brand string
from these leaves ([Linux v6.18 get_model_name](https://github.com/torvalds/linux/blob/v6.18/arch/x86/kernel/cpu/common.c#L740-L752)).
That still leaves feature and family/model information exposed. These
controls were verified in source; no masked-profile guest was booted.

## Storage probe correction

The first storage run failed its filesystem-type assertion. A diagnostic
guest showed two mounts at `/nix/store`, both `overlay`: the writable
overlay and a read-only bind mount. `findmnt` printed two lines, while the
probe expected one. A write through `nix-store --add` succeeded. The probe
now deduplicates filesystem types, still requiring every reported type to
be `overlay`. Confirmed the bind mount in pinned nixpkgs's
`nixos/modules/system/boot/stage-2-init.sh` (store mount options block).

The complete agent / forge / agent rerun exited zero. The disposable
Codex marker persisted in both directions; each guest's new Nix store
path was absent in the next guest. All had only loopback networking and
healthy systemd state. Forge saw its host-built launcher and its Nix
database registration through the read-only host store. No provider login
or model call was attempted.

## Host build and runtime overrides

Cedrus and the current machine both evaluate to `x86_64-linux`. The cedrus
toplevel build passed after the launch-sizing change:
`/nix/store/dcamr2y9am49gnxm64qwhfq6jmkh7z1k-nixos-system-pc-27.05.20261217.1e69be9`.
Existing Stylix/Home Manager version and river option-rename warnings
remain. Nothing was switched.

The owner clarified that sizing means flags supplied when launching,
not hotplug after boot, and approved a small wrapper. The experimental
launcher now accepts the existing `--cpus` and `--mem` flags. Cloud
Hypervisor rejects duplicate CPU/memory options, so the wrapper replaces
the upstream runner's fields, preserving the rest (including shared RAM).
When reducing CPUs below a compiled disk queue count, it reduces that
disk to one queue: CH validates queue count against boot vCPUs
([v55.0 validation](https://github.com/cloud-hypervisor/cloud-hypervisor/blob/v55.0/vmm/src/config.rs)).
An evaluation warning calls for review/removal if upstream begins handling
the launch-sizing variables.

Real offline guests passed CPU-count and `lsmem --bytes` assertions:

| Launch arguments | Guest CPUs | Guest memory |
| --- | ---: | ---: |
| `--cpus 3 --mem 2G` | 3 | 2147483648 bytes |
| `--cpus 1 --mem 1536M` | 1 | 1610612736 bytes |
| No overrides | 2 | 4294967296 bytes |

The initial one-CPU run caught the disk queue constraint; the corrected
wrapper passed all three cases. This changes the standalone experiment;
the installed templates still select QEMU.

## Network smoke test

`bash docs/research/check-vm-run-network.sh` exited zero after correcting
its namespace inspection. The first attempt failed before releasing the
guest to make requests: `nsenter` tried to change supplementary groups
and reported `setgroups failed`. Added `--preserve-credentials`, matching
the existing launcher's mount-namespace helper. Checked the behavior in
[util-linux v2.42.4 nsenter.c](https://github.com/util-linux/util-linux/blob/v2.42.4/sys-utils/nsenter.c#L797-L805).

The successful run verified healthy guest boot, the expected IPv4 lease,
a network namespace distinct from the host's, failure to reach TEST-NET-1
with an increased IPv4 reject counter, and successful DNS/public HTTPS to
example.com. No private service was probed. This is a smoke test, not a
complete isolation test; an aggregate counter cannot attribute every
rejection.

The QEMU regression also exited zero. It used the same corrected script
from a temporary copy, with only the package assignment replaced by
cedrus's newly built QEMU launcher and the template name changed to
`untrusted`. The shared firewall path passed the same checks.

Shell syntax and ShellCheck passed for all three research scripts, with
SC2016 excluded because the guest error traps intentionally defer variable
expansion. `git diff --check` passed. The index stayed empty.

## Controlled isolation fixtures

`check-vm-run-isolation.py` runs in a rootless user/network/mount namespace
with only loopback and a synthetic veth link to a peer namespace. The
peer supplies fake internet, LAN and DNS endpoints. There is no physical
interface or route to the real host network. Positive controls require
every fixture to answer TCP and UDP before testing blocked access. An
unfiltered pasta control additionally verifies public IPv4 and IPv6.

The test uses the actual launchers and filter, plus Python/DNS tools in
disposable `isolation.cloud-hypervisor` and `isolation.qemu` guests. It
does not use agent storage. The guest and an unprivileged, capability-free
process in the VMM's actual user/network namespace exercise the socket
boundary separately. Cloud Hypervisor's inner passt supports both address
families. Its guest IPv6 prefix is private (`fd00::/64`), with `fe80::1` as
the router; it does not copy the host's LAN prefix. The dual-stack fixture
waits for a usable IPv6 source and route before traffic tests. Address/route
events avoid assuming DAD/SLAAC readiness from boot completion. QEMU's
site-scope prefix did not satisfy the earlier networkd IPv6 readiness check;
the guest already had its address/default route, so the fixture was corrected.

Both backends produced the same results: 40 guest TCP/UDP checks, twelve
guest DNS/hostname checks, 36 checks at the unprivileged socket boundary,
and external inbound-listener and capability checks per backend.

- TCP/UDP to host, startup on-link globally addressed LAN, all three RFC
  1918 ranges, CGNAT tailnet, link-local, IPv4-mapped private IPv6, ULA and
  IPv6 tailnet fixtures stayed blocked. The guest gateway and the DNS
  forwarder's non-DNS ports also stayed blocked.
- A/AAAA DNS forwarding worked over UDP and TCP. Names resolving to
  private IPv4/IPv6 fixtures did not permit HTTP to them; public fixture
  names did.
- Real TCP/UDP listeners inside the guest passed loopback positive
  controls and remained unreachable from the external fixture namespace.
  The VMM user could not administer nftables.
- **IPv6 egress now passes.** The shared filter permits only NDP
  solicitations/advertisements with hop limit 255 ahead of destination
  rejections. Public IPv6 TCP/UDP passes in both guests and their socket
  namespaces, while protected addresses stay blocked. NDP's purpose
  and hop-limit validation are specified by [RFC 4861](https://www.rfc-editor.org/rfc/rfc4861.html).
  The owner requested IPv6 support after the earlier failing fixture and
  lab-only diagnostic. The fix is built, not applied.
- **Startup-route limitation reproduced.** After adding new synthetic
  global IPv4/IPv6 LAN routes to the outer lab, their fixtures remained
  reachable from the VMM namespace. The launcher snapshots routes once;
  this is the existing accepted limitation in THREAT_MODEL and DECISIONS
  (2026-12-06 round 2), now exercised with working IPv6. The owner accepts
  stopping VMs before network changes and restarting afterward. No
  automatic route monitoring or switch hook was added.
- The benchmarking-range FakeDNS exception remained reachable, matching
  the owner's 2026-12-07 decision to allow `198.18.0.0/15`.

Both revised suites exited zero. The suite does not prove the absence
of implementation bugs or cover every packet shape. It exercises the
stated destination classes, DNS, TCP/UDP, inbound listeners and host
namespace privileges. No real private service or account was used.

## Network design

The QEMU path uses guest NIC → built-in user networking → sockets in the
filtered private namespace → outer pasta → host network. The retained CH
comparator substitutes vhost-user and inner passt for QEMU's user network.
Both socket paths filter OUTPUT. Outer pasta disables inbound forwarding
and host-gateway mapping. A single explicit DNS forwarder points at the
host resolver.

The experimental CH backend uses guest NIC → owned private TAP → kernel
forwarding/NAT → outer pasta. The normal launcher's namespace owner
creates the TAP, addresses, forwarding, NAT and INPUT/FORWARD policy
before the nested UID drop. The VMM opens its owned TAP without network
administration capabilities. The lab no longer creates networking or
uses a FIFO barrier. OUTPUT and FORWARD jump to one nftables destination
chain, including the startup route snapshot; address lists are not cloned.
INPUT drops guest traffic except required neighbor discovery, and return
forwarding requires connection state. No host bridge, root service or
host-wide forwarding is used.

The integrated path built and passed the full disconnected matrix at one
CPU/2 GiB. This verifies the normal launcher setup rather than the previous
lab setup. QEMU backend extraction and the shared-filter regressions passed for QEMU
and the retained CH+passt comparator. All suites reported zero failures;
the accepted new-global-route gap remains explicit.

TAP avoids inner passt and its additional guest-RAM mapping. It also
delivers guest Ethernet frames to the host kernel network stack; it does
not establish a stronger security boundary merely by removing a helper.
See the [kernel TAP documentation](https://www.kernel.org/doc/html/latest/networking/tuntap.html).
Local performance and isolated agent/forge workflows are recorded below; provider-account workflows remain untested.

The TAP matrix also passed at one CPU and 2 GiB, with guest-reported
CPU/memory assertions. It needs a single RX/TX queue pair and a matching
persistent TAP flag; checked in the
[pinned CH TAP source](https://github.com/cloud-hypervisor/cloud-hypervisor/blob/v55.0/net_util/src/tap.rs#L172-L180).
The launch-sizing wrapper reduces compiled NIC queues when shrinking
CPUs, in addition to handling disk queues. The first one-CPU TAP attempt
caught the persistent multiqueue flag mismatch; the corrected fixture
passed. The default two-CPU TAP run and one-CPU run each exited zero.

## Remaining checks

- Choose whether to pursue a CPU profile compatible with the existing
  fingerprint goal; host-model exposure is a confirmed difference.
- Local throughput, launch-to-archive and group/helper memory are now
  measured in the [network report](vm-run-network-perf.md). CH/TAP upload
  retransmissions and TAP download variability need diagnosis. A fully
  tuned implementation comparison and networked closure comparison remain open.
- CPU exposure and network performance still determine whether CH should
  replace QEMU. Normal TAP integration and the isolated network-enabled
  agent/forge workflows pass; installed templates remain QEMU.
- Keep the accepted stop-before-switch/restart-afterward procedure. A
  post-change deny-list refresh alone has a race; automatic protection
  would need to block egress before a transition and reopen it only after
  rebuilding policy. That mechanism has not been added.

## Integrated agent/forge workflows

`check-vm-run-workflows.py` passed agent → forge → agent with empty isolated
storage, a synthetic uplink and no physical network connection. Each
four-vCPU template launched with two CPUs/2 GiB; guest CPU count, physical
memory and TAP IPv6 route were asserted. NIC queue reduction keeps one
RX/TX pair per requested vCPU, matching the persistent multiqueue TAP.

The test verifies kept Codex markers in both directions, fresh writable
Nix overlays, forge's read-only host store and copied database registration,
Nix/Codex CLI startup, initial writable shares, attach, live read-only
mounts, actual append/create denial with host-side checks, busy-mount
rejection, unmount, normal exit and explicit stop cleanup. It uses no
accounts and does not establish external-provider login compatibility.

Cedrus builds `/nix/store/s5ia6xpwvl7hqd2sg4jgzc75x2z8f83d-nixos-system-pc-27.05.20261217.1e69be9`.
No activation. The [alternative-project source review](../vm-run-alternatives.md)
is separate from performance evidence; no replacement was adopted.

## Local network performance follow-up

See [the five-run report](vm-run-network-perf.md) and sanitized evidence.
QEMU has faster and steadier downloads in the tested paths. TAP starts
sooner and uses less memory but has unstable throughput and high upload
retransmissions. This is not evidence for migrating to CH for network
performance; CPU exposure policy remains unchanged. All 15 measured
launches used two CPUs/4 GiB and passed the application checks. A separate
2 GiB QEMU diagnostic failed during initrd decompression and needs recheck.
