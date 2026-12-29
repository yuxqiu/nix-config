> Historical experiment, ended 2026-12-20. Cloud Hypervisor was removed after
> production snapshot `fc749b4`. Commands below describe that experiment and
> are obsolete; use [the current runbook](../../RUNBOOK.md) for QEMU checks.

# Local vm-run network measurements

2026-12-20, cedrus. **QEMU has the strongest and most consistent download
throughput in the tested configurations. CH+TAP starts sooner and uses less
memory, but its network throughput is unstable. This does not justify a
CH migration for network performance.** Upload distributions overlap;
higher TAP medians do not establish a repeatable upload advantage.

Five fresh launches per path, interleaved with rotated/reversed order.
Each cell is **median (minimum–maximum)** across those five launches.
All guests have two vCPUs and 4 GiB; no system configuration was activated.

## TCP throughput

Two parallel streams, three measured seconds plus one omitted warmup
second per direction/family, iperf3 3.21. Upload is guest → fixture server;
download is fixture server → guest. Values use receiver-side byte counts.

| Path | IPv4 upload, Gbit/s | IPv4 download, Gbit/s | IPv6 upload, Gbit/s | IPv6 download, Gbit/s |
| --- | ---: | ---: | ---: | ---: |
| QEMU + user networking | 3.81 (3.33–3.88) | 7.03 (6.82–7.21) | 3.45 (1.73–3.63) | 6.67 (6.26–7.24) |
| CH + passt | 3.43 (0.50–6.13) | 3.64 (3.55–3.97) | 1.68 (0.78–5.42) | 3.58 (3.47–3.79) |
| CH + TAP | 6.65 (1.38–10.38) | 2.40 (0.14–3.25) | 7.37 (0.67–9.05) | 1.76 (0.30–3.17) |

## Startup and memory

Launch-to-archive includes VM startup, SSH, usable IPv6 source/route,
benchmark readiness/idle memory sampling, then one complete 64 MiB IPv4
HTTP download and checksum verification. Builds are excluded. It includes
the Python fixture startup, so it is not a bare hypervisor boot time.

Group PSS sums the VMM, outer pasta, virtiofsd, namespace holder and any
inner passt. It includes resident guest pages. The server, host SSH client
and launcher are outside that process group. PSS apportions shared pages;
summing helper RSS would double-count some guest mappings. These are
fixture working sets, not empty-VMM overhead or incremental memory costs.

| Path | Ready, s | Launch → verified 64 MiB, s | Idle group PSS, MiB | After workload PSS, MiB |
| --- | ---: | ---: | ---: | ---: |
| QEMU + user networking | 8.18 (7.82–9.20) | 8.63 (8.41–9.63) | 727.7 (724.4–734.3) | 798.5 (773.0–812.7) |
| CH + passt | 7.23 (7.03–7.52) | 7.55 (7.43–7.87) | 625.4 (623.1–630.6) | 689.6 (669.7–700.8) |
| CH + TAP | 5.11 (4.98–5.70) | 5.71 (5.31–6.05) | 614.8 (613.7–618.7) | 684.2 (670.0–723.2) |

The inner passt's median idle PSS is 12.4 MiB. This is not an exact
additional-memory estimate because it can include apportioned guest pages.
CH+TAP's total idle group PSS is about 113 MiB below QEMU here.

## HTTP latency and complete downloads

Each family/run uses 100 validated sequential requests on a warmed
persistent HTTP/1.1 connection. The server disables Nagle's algorithm.
Latency cells summarize the per-run median; they are not pooled-request
percentiles. Small-response IPv6 ranges overlap across all paths, and TAP's
IPv4 latency range overlaps QEMU's. No broad small-request latency win.

Archive transfer cells include connection setup, all 64 MiB and checksum
validation, excluding VM startup. These archive downloads occur during the
workload, separately from the first launch-to-archive timer.

| Path | IPv4 small response, ms | IPv6 small response, ms | IPv4 64 MiB, s | IPv6 64 MiB, s |
| --- | ---: | ---: | ---: | ---: |
| QEMU + user networking | 0.125 (0.115–0.126) | 0.254 (0.137–0.436) | 0.247 (0.237–0.272) | 0.285 (0.249–0.322) |
| CH + passt | 0.099 (0.082–0.100) | 0.248 (0.102–0.349) | 0.261 (0.227–0.276) | 0.309 (0.236–0.379) |
| CH + TAP | 0.115 (0.081–0.146) | 0.197 (0.151–0.343) | 0.701 (0.527–2.374) | 0.958 (0.370–3.586) |

## Validation and retransmissions

All 15 measured sessions exited successfully: 60 iperf tests with positive
received bytes, 3,000 measured small HTTP responses, and 45 complete 64 MiB
archive downloads with matching hashes. Warmup requests are additional.
The measured TCP receivers counted 86.0 GiB. Application failures: zero.
TCP retransmissions are distinct from failed application requests:

| Path | IPv4 upload retransmissions per run | IPv6 upload retransmissions per run |
| --- | --- | --- |
| QEMU + user networking | 0, 0, 0, 0, 0 | 0, 0, 0, 0, 0 |
| CH + passt | 6878, 1892, 1802, 6231, 2960 | 6469, 9968, 9777, 7911, 5977 |
| CH + TAP | 35673, 38322, 16936, 37082, 25050 | 23950, 29879, 33982, 26096, 34575 |

All measured download tests reported zero sender retransmissions. CH's
upload retransmissions and TAP's download stalls remain diagnostic work;
zero application failures does not imply a loss-free path. Do not choose
an implementation from the unstable upload medians.

## Controls, settings and limits

- The fixture is a rootless user/network/mount namespace with only a
  synthetic veth peer. No physical interface, real LAN, private service,
  provider account or WAN is involved. The server has synthetic public
  IPv4/IPv6 destinations so the normal destination policy remains active.
- One direct-veth capacity control with the same two-stream workload
  reached 144.6–164.2 Gbit/s across the four directions/families. This is
  one diagnostic run, not a five-run comparison. It establishes substantial
  fixture headroom. These RAM-to-RAM local transfers have no physical-NIC
  speed limit; the results do not predict internet bandwidth.
- Separate unreported P1/P2 diagnostics exercised every path before
  measurement. P2 improved several download results; there is no universal
  stream-count optimum. The five measured runs all use P2. Normal release
  packages, guest CPU policy, queues and production flags are retained;
  CH TAP checksum/segmentation offloads are enabled. No CPU pinning,
  zero-copy iperf flag, buffer/sysctl tuning or host service changes.
- This compares complete current paths, not isolated VMM implementations:
  QEMU's built-in user network, CH vhost-user+passt, and CH TAP+kernel NAT;
  all retain outer pasta. QEMU+TAP was not measured. Untested offload/queue
  tuning and the unresolved loss/stall mechanism prevent a general ranking
  of hypervisors or a claim about their maximum throughput.
- Shared 16-logical-CPU desktop, initial load 1.16/1.96/1.94. Other workloads
  stayed running; interleaving limits drift bias but cannot remove it.
  Packages: QEMU 11.1.2, CH 55.0, passt 2026_07_16.090d739, guest kernel
  6.18.68. Four-GiB guests were used consistently. A preliminary 2 GiB QEMU
  diagnostic failed with initrd decompression corruption before measurement;
  its cached initrd passed Nix store integrity verification. It is not a
  throughput sample and needs a separate smaller-memory launch recheck.

## Bottleneck evidence

A separate P2 profiling run is excluded from the five-sample results. CPU
percentages below are relative to one logical CPU, so a VMM using several
threads may exceed 100%. Process totals include exited worker threads;
busiest-thread values cover threads alive at both samples.

- QEMU download: busiest VMM thread 97–98%, total VMM about 215%; outer
  pasta about 35%. The saturated VMM thread is a CPU constraint in this path.
- CH+passt download: inner passt about 99%, outer pasta 95–96%, busiest VMM
  thread 99–100%. Multiple stages approach a one-thread ceiling.
- CH+TAP download: outer pasta about 98%, total VMM about 360–366%, with
  a busiest VMM thread near 95%. Removing inner passt did not remove the
  saturated outer transport or the substantial VMM CPU cost.
- Endpoint CPU is much lower: guest iperf at most about 21% and the
  fixture iperf process at most about 33% in this diagnostic. Together with
  the direct-veth control, this rules out generator saturation as the
  explanation for these VM rates.
- Lossy CH/TAP uploads can show low CPU use while retransmitting heavily.
  The origin of those retransmissions and the TAP stalls has not been
  localized. Profiles identify download CPU constraints, not a complete
  explanation of upload variability. A throughput-capacity or adoption
  verdict for an optimized CH path remains inconclusive.

The pinned microvm runners show why these are different paths: QEMU
`type=user` uses a single-queue user backend; CH passt uses vhost-user,
and CH TAP uses kernel forwarding/NAT with checksum/segmentation offloads.
See the [sanitized diagnostic evidence](vm-run-network-profile.json).

## CPU exposure decision

QEMU remains selected, preserving the 2026-11-28 fingerprint decision:
a shared named x86 CPU model instead of the real host model. The CH test
still uses `host` and exposes the host model to guest software. No custom
CPU profile or cosmetic brand-string override was added. CPU count and RAM
launch overrides are already implemented and are a separate concern.

CH 55.0 provides the built-in `host` selector and experimental file
profiles, without QEMU's named-model catalogue. Its file profiles describe
CPUID/MSR capabilities and need validation/maintenance; they are supported
on x86-64 KVM, while other architectures support host only. The migration
choice is accepting host-model visibility or maintaining a validated
custom profile. The current recommendation is to keep QEMU and avoid that
maintenance until CH demonstrates sufficient end-to-end benefit.

Sources: [CH 55 CPU profiles](https://github.com/cloud-hypervisor/cloud-hypervisor/blob/v55.0/docs/cpu.md#profile),
[iperf manual](https://software.es.net/iperf/invoking.html), and the pinned
microvm.nix QEMU/CH runners. The [runbook](../../RUNBOOK.md#local-network-performance-baseline)
contains reproduction commands. [Raw sanitized measured samples](vm-run-network-measurements.json)
and [checked summary](vm-run-network-summary.json) accompany the report.
