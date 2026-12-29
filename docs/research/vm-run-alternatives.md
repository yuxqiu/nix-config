# Reducing maintenance of QEMU-only vm-run

Current choice: shared rootless libvirt/QEMU management is adopted with owner
approval. [Current design and validation](vm-run-management-design.md). The
comparison below records the 2026-12-20 source review and the 2026-12-21
compatibility investigation; private-daemon checkpoint commands are historical
[archive material](archive/vm-run-libvirt-handoff.md).

The relevant question is which existing vm-run responsibilities disappear
when we adopt another foundation. microvm.nix already builds the guest
kernel/initrd, store image, writable store disk, QEMU device command and
architecture-specific configuration. Those are not all local code today.

| Responsibility | Standard NixOS QEMU module | NixVirt + libvirt/QEMU |
| --- | --- | --- |
| Guest kernel/initrd/store and writable store | Built in; overlaps what microvm.nix already supplies | Still needs a NixOS guest/image builder |
| QEMU device arguments and virtiofsd lifecycle | Built in for declared shares | Managed by libvirt, including shared memory backing |
| Per-launch CPU/RAM with virtio-fs | Appended CPU overrides possible; shared RAM backend is sized at build time, so memory needs integration | Per-launch domain XML can describe CPU/RAM and matching memory backing |
| Start/list/stop/process tracking | Runner starts processes and forwards signals; vm-run instance IDs/list/attach still need integration | Transient domains, list/destroy and autodestroy are upstream features |
| Same caller-owned files at guest UID 1000 | Must verify UID settings under our nested namespace | Explicit caller ID maps pass in the prototype; session defaults map guest root → host caller, other IDs → subordinate IDs |
| Live directory mounts with submount inode identity | Helper currently hard-codes no-announce-submounts; our behavior needs verification/adjustment | Private-session prototype passes live read-only/busy mounts with the approved work propagation setup |
| Public-only egress, startup LAN snapshot, capability-free VMM | Our namespace/filter policy still needed | Private-session prototype passes the existing filter/capability suite; session mode alone does not supply this policy |
| Selected agent state with current HM files, shared by agent/forge | Our preservation/mergerfs policy still needed | Same; a persistent VM disk does not implement this policy |

## Standard NixOS runner: real reuse, limited demonstrated savings

The checked pinned `qemu-vm.nix` generates
`memory-backend-memfd,...size=virtualisation.memorySize` and appends
`$QEMU_OPTS` afterward. Its `run_qemu` helper supervises virtiofsd and
forwards signals, but hard-codes `--no-announce-submounts`, UID translation
and disabled virtiofsd seccomp. vm-run's live mounts use announce-submounts
and its existing nested UID mapping. Those differences are integration
work to test, not reasons to assume an upstream runner is insecure.

A local QEMU argument validation reproduced the RAM issue: a fixed 4 GiB
shared backend plus a 2 GiB `-m` override exits with
"Machine memory size does not match the size of the memory backend".
No guest boot or KVM was needed for that check. Merely forwarding vm-run's
launch flags to this runner would not preserve the current RAM contract.

A full standard-runner prototype could still pay off, especially if we
choose a mainstream machine model. That payoff is unverified: compare
code actually removed, remaining adapters, launch sizing, live mounts,
stable identity and the full isolation suite before replacing microvm.nix.
Do not switch the machine type or migrate existing logins silently.

## Libvirt: the larger delegation option

NixVirt supplies Nix declarations for libvirt objects. It is not the guest
image builder and should not be confused with libvirt's runtime features.
Libvirt supports rootless `qemu:///session`, transient domains created
from per-launch XML, and autodestroy when the creating connection closes.
It can genuinely replace process bookkeeping, QEMU argument assembly and
virtiofsd supervision. It is not limited to persistent VMs.

The private-session prototype now verifies filter ownership, caller UID/file
ownership, state layering and live read-only/busy mounts. It preserves the
existing machine, named CPU and namespace policy. This is a compatibility
proof; a private daemon per run does not yet provide discovery through the
caller's default libvirt session or reduce local management code. Cache/ACL/
custom helper-argument parity also remains open. A direct external destroy probe stops the VM but returns EOF as current
teardown kills the private daemon before the RPC completes. Shared management
and lifecycle ownership need a design. Keep the scaffold in research
until those integration gates are addressed; no host service or privilege
change is implied. [Results](archive/vm-run-libvirt-handoff.md).

## Preferred management direction

The owner prefers libvirt as the VM management layer. That is the right
layer to delegate lifecycle and device/helper management. Proposed division:
Nix builds guest artifacts/configuration; vm-run translates per-launch
workspace/resource policy; libvirt owns domain lifecycle and VMM/helper
configuration. QEMU is the initial driver target. This is a direction for a
prototype, not an already implemented migration.

Libvirt is cross-platform, including local QEMU/HVF operation on macOS.
Driver/feature availability differs by platform, and our Linux namespace/
nftables policy still needs a platform-specific implementation. Portable
management does not make all current containment machinery portable.

Cloud Hypervisor is an official libvirt driver with session/system URIs.
The current driver page does not call it experimental; it says "in its
early stage under active development" and describes limited feature
coverage. Treat this as a driver coverage caveat, not unsupported status.
The removed hand-written launcher was an experiment; that label does not
transfer to libvirt's official support. Use the driver API support matrix
and feature tests when assessing it later. Existing measurements compare
our custom paths, not the maximum performance of a libvirt-managed driver.
No alternative driver is restored by choosing libvirt management.

The prototype passes launch CPU/RAM, stable identity/caller ownership,
transient cleanup, managed virtio-fs live read-only/busy mounts, the existing
public-only IPv4/IPv6 filter/capability boundary and agent/forge persistence.
Accounts and installed configuration were excluded. Production integration
must also preserve all share options, decide private-domain discovery and
replace lifecycle code rather than stack the scaffold on the current CLI.

Sources: [platforms](https://libvirt.org/platforms.html),
[macOS/HVF](https://libvirt.org/macos.html),
[official CH driver](https://libvirt.org/drvch.html),
[per-driver API matrix](https://libvirt.org/hvsupport.html).

## Changes adopted now

- A single QEMU argument module, without a backend framework or dispatch.
- Private work propagation for sandboxed file helpers, with one bind helper
  preparing read-only mappings before publishing them. Original QEMU and
  libvirt workflows/isolation pass; the production manager is unchanged.
- QEMU's existing user networking plus outer pasta; no private TAP routing,
  forwarding/NAT or extra guest-RAM-mapping network helper.
- IPv6 neighbor-discovery allowance, positive-controlled disconnected
  isolation tests, real read-only write probes and explicit network-switch
  procedure retained from the investigation.
- Exactly 2 GiB now fails explicitly on the affected x86 microvm machine,
  extending upstream's existing warning to runtime overrides. No silent
  memory rounding, disabled ACPI or machine-type/fingerprint change.

The two-GiB restriction follows microvm.nix issue #171 and the reproduced
hang/corrupt initrd. QEMU's issue #3454 describes an initrd/ACPI placement
overlap. It does not affect the accepted 3 GiB workflow fixture. The
runtime guard has an evaluation warning to revisit it when upstream drops
its corresponding warning.

Primary sources:

- [NixOS QEMU module](https://github.com/NixOS/nixpkgs/blob/master/nixos/modules/virtualisation/qemu-vm.nix)
  and [runner helper](https://github.com/NixOS/nixpkgs/blob/master/nixos/modules/virtualisation/run-qemu/run_qemu/__init__.py).
  Checked both upstream and the pinned source used by this flake.
- [NixVirt](https://github.com/AshleyYakeley/NixVirt#readme),
  [libvirt session driver](https://libvirt.org/drvqemu.html),
  [transient domains/autodestroy](https://libvirt.org/manpages/virsh.html#create),
  [unprivileged virtio-fs](https://libvirt.org/kbase/virtiofs.html#running-unprivileged).
- [microvm.nix issue #171](https://github.com/microvm-nix/microvm.nix/issues/171),
  [QEMU issue #3454](https://gitlab.com/qemu-project/qemu/-/issues/3454).
- [Prior rootless virtio-fs audit](2026-11-30-microvm-virtiofs-unprivileged.md).

Historical comparison results remain in [archive](archive/README.md).
They are evidence from a removed experiment, not active build paths.
