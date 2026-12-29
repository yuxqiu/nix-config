> Historical design: rejected by the owner in favor of native microvm.nix reuse. This is not the current migration plan. Relative links below refer to the original research directory.

# vm-run management design

Status: adopted with owner approval on 2026-12-21; configuration is build-checked,
not activated by the agent. QEMU remains the hypervisor. The CLI, CPU/identity,
resource, workspace, isolation and agent/forge state contract is retained.

## Ownership

| Component | Responsibility |
| --- | --- |
| microvm.nix/Nix | Guest kernel/initrd/store artifacts and volume initialization |
| Shared rootless libvirt | Domain state, QEMU/device control and virtiofsd lifecycle |
| User systemd service | Daemon lifetime and whole managed-cgroup failure cleanup |
| Foreground vm-run | Workspace, seeds/storage, prepared namespaces, creating connection and primary SSH session |
| Namespace holder | Privileged owner of one VM's user/net/mount namespaces; stdin is the creator lease |

The implementation lives in modules/virtualization/vm-run. _cli.py implements
commands and policy lifetimes; _domain.py is a pure XML description from guest
artifacts plus run context; _namespaces.nix builds Linux filter/mount helpers;
_service.nix declares the shared rootless service/socket; vm-run.nix builds guest
artifacts and _launcher.nix packages the CLI/completions. No custom shared broker
or generic backend framework is introduced.

## Launch and guest identity

vm-run creates its namespace owner with unshare without PID/fork flags, waits for
readiness, and pins user/net/mount descriptors. Stock pasta attaches through
--userns/--netns. The netns path refers to the holder, which pasta can access after
joining that user namespace. A private FIFO observes pasta's post-configuration
PID notification; filters and work binds are installed before a VMM/helper starts.

Supported emulator/filesystem binary entry points enter those namespaces,
validate captured namespace identities, create the UID1000/GID100 mapping and
exec the real executable with the original arguments/FDs. They preserve the
actual host PID libvirt records. VMMs use host PID/procfs semantics; per-VM user,
network, mount and filter-authority boundaries remain separate.

Each domain has a fresh control UUID/name and SSH key/vsock CID. Native hwuuid
preserves the guest hardware UUID independently; hostname, machine ID, MAC and
named x86 CPU policy stay stable. CPU count/RAM are native per-launch XML values,
including matching shared memory backing. Device transport is explicit MMIO on
x86 microvm. Shares preserve cache/read-only/ID-map settings and concrete
ACL/custom helper arguments. Only work propagates mounts to virtiofsd's slave
sandbox; the common bind helper makes read-only mounts read-only before exposing
them. Host mounts remain private.

## Authority and failure handling

One filesystem management socket directory uses private DAC and is masked
read-only inside each VM/helper mount view. Pathname sockets cross network
namespaces, so the mapped VMM UID alone cannot withhold this authority. Direct
socket and daemon/creator proc-root aliases are tested as denied. An escaped
VMM still has the caller's filesystem reach under the accepted threat model;
this mask is not a complete filesystem sandbox. Abstract sockets were rejected
because they discard filesystem DAC without equivalent rootless RPC authentication.

Domain state/list/destroy belongs to libvirt. Normal cleanup destroys the domain
before releasing namespaces/work files. Closing the creating connection uses
AUTODESTROY; stopped events never kill the shared daemon. Creator SIGKILL closes
the holder's lease and connection, and pasta's native namespace watch exits.
The primary SSH session monitors holder/pasta pidfds; either failure stops the VM.
The shared service uses KillMode=control-group and Restart=on-failure: rootless
libvirt skips per-domain cgroups, so manager failure must reap its whole group.

Context/mappings are atomically published before blocking setup. Creator PID and
creation time belong to one context value, used only to cancel setup/policy; a
pidfd pins the verified process during signalling and waiting. VM liveness stays
in libvirt. stop cancels an initializing creator and recovers hard-crashed context.
Bounded host setup commands run under GNU timeout process groups, with parent-death
notification armed by setpriv before bash verifies its parent. Cancellation or
creator death terminates command descendants without a custom host supervisor.

Network policy remains private QEMU user-network sockets → filtered namespace
→ pasta uplink. Non-public/startup-route destinations are denied, with explicit
DNS and IPv6 neighbour-discovery allowances. Stop/restart before changing
networks remains necessary for newly routed globally addressed LANs. No host
bridge/NAT/firewall service or new standing privilege is added.

## Validation and limits

The unified builder is [vm-run-checks.nix](vm-run-checks.nix); the actual CLI
fixture is [check-vm-run-integrated.py](check-vm-run-integrated.py). Current commands
are in [RUNBOOK](../RUNBOOK.md#vm-run-libvirtqemu-management). Private daemons and
synthetic data avoid installed services/accounts; the explicitly authorized
service suite uses and removes one disposable transient user unit.

Acceptance covers offline boots, native resource overrides, stable identity,
caller writes, initial/live read-only effects, export-root ACL/cache/custom args,
attach/mount/umount/stop, two simultaneous namespaces/domains, external destroy
and second survival, creator/holder/pasta hard failures, seed/disk SIGTERM/SIGKILL/
stop cleanup, daemon cgroup crash/restart recovery, full disconnected dual-stack
isolation, agent/forge/agent state workflows, and shell completion. Daemon startup/
readiness/list/stop strace records no IPv4/IPv6 connection/send/listener attempts.

Exactly 2 GiB retains the reproduced upstream microvm initrd/ACPI guard. Mapped
announced-submount ACL writes return EOPNOTSUPP in both the earlier and adopted
runners, while the export root supports ACLs; cause is not established. The user
applies the configuration after stopping old direct-runner VMs; no live migration
adapter exists. This Linux namespace policy is not automatically portable merely
because the libvirt API has other host drivers.

Adoption prioritizes supported VM management and clear ownership; raw line count
is not an adoption gate. Decision history and intermediate measurements are in
[DECISIONS](../DECISIONS.md); historical checkpoints/patches are in
[archive](archive/README.md).

## Future Cloud Hypervisor eligibility

CH remains a possible optional backend. Stock libvirt12.8 rejects filesystem
devices, verified by [the driver probe](check-vm-run-ch-driver.py) and source;
CH itself supports virtiofs. Fixing that gate would reopen testing. A validated
CPU-exposure/profile path, rootless network/device coverage, all existing
identity/mount/state/isolation checks and performance measurements would still
be required. CH55 file CPU profiles are experimental; no default enablement,
upstream ETA, custom driver or CPU-policy exception is selected.

## Primary references

- [Domain XML and native hwuuid](https://libvirt.org/formatdomain.html#general-metadata)
- [QEMU session driver](https://libvirt.org/drvqemu.html)
- [Official CH driver status](https://libvirt.org/drvch.html)
- [CH55 CPU-profile status](https://www.cloudhypervisor.org/blog/cloud-hypervisor-v55.0-released/)
- [virtiofsd ACL modes](https://gitlab.com/virtio-fs/virtiofsd/-/blob/main/README.md)
- Pinned libvirt12.8 qemu_virtiofs.c (cache/ID maps), qemu_command.c (hwuuid), qemu_namespace.h, ch_domain.c and domain_cgroup.c.
- Pinned passt2026_07_16.090d739 passt.c main (PID readiness after setup) and pasta.c (namespace loss watch).
- [GNU timeout process-group/parent-death handling](https://github.com/coreutils/coreutils/blob/master/src/timeout.c) and [setpriv parent-death setup](https://github.com/util-linux/util-linux/blob/master/sys-utils/setpriv.c), checked against runtime cancellation effects.
