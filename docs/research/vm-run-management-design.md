# vm-run: host-selected microvm.nix backends

Status: implemented on cedrus (QEMU backend), built, not applied. Guest boot
acceptance is pending a host with `/dev/kvm`. History: [DECISIONS](../DECISIONS.md)
("vm-run: host names its backend; per-run values as runtime arguments"),
[superseded design](archive/vm-run-shared-libvirt-design.md).

## Configuration contract

- `modules/virtualization/vm-run/_backends/<name>.nix` is one guest NixOS
  module per hypervisor: its choice, device policy, network transport and the
  translation of per-run values into its arguments. The file names are the
  backend names. Add a backend when its behaviour is tested.
- `profiles/hosts/<host>/vm-run.nix` names the host's backend
  (`programs.vm-run.backend = "qemu"`, an enum of the files above) and adds
  the host's own guest settings in `programs.vm-run.guest` (cedrus: the named
  `microvm.cpu`). A backend asserts the settings it needs.
- `templates/*.nix` describe guest workloads with ordinary NixOS and
  `microvm.*` options and vm-run's `seeds`, `shares`, `storage` and
  `internet`. They never mention a hypervisor.

Each guest is `nixosSystem` of: guest base (`_guest.nix`), the named backend,
the host's `guest` module and the template. Its runner is microvm.nix's
`microvm-run`, used as is.

## Per-run values

The launcher passes per-run values in the environment: `VM_RUN_DIR`,
`VM_RUN_CID`, `VM_RUN_SEED`, `VM_RUN_STORAGE`, and `VM_RUN_CPUS`/`VM_RUN_MEM`
when given. The backend turns them into hypervisor arguments through
upstream's `microvm.extraArgsScript`, which `microvm-run` runs when the VM
starts (pinned `lib/runner.nix`, `runtime_args`). Nothing is evaluated or
realized at launch: no generated Nix, no flake lookup, no GC roots.

`--mem` stays launch RAM capacity; ballooning is separate and not part of the
CLI. For QEMU, a repeated `-m`/`-smp` takes the later value, and the backend's
own shared memfd backend replaces the runner's RAM.

Shares stay `vm-run.shares` (microvm.nix's share type), not `microvm.shares`:
with shares in `microvm.shares`, the pinned QEMU runner adds
`-numa node,memdev=mem -object memory-backend-memfd,id=mem,size=<mem>M`
(`lib/runners/qemu.nix`, `useSharedMemory`), fixing the memory at build time.
The guest base mounts them and starts one virtiofsd per share in
`microvm.preStart`, so the runner needs no wrapper.

The QEMU backend uses `qemu_kvm` (host architecture only); upstream would
pick the all-architectures `qemu` for any named `microvm.cpu`. It appends
`-enable-kvm`: with a named `microvm.cpu` the pinned
runner leaves it out and asks for `accel=kvm:tcg`, which would fall back to
emulation without KVM.

## Ownership

| Component | Responsibility |
| --- | --- |
| microvm.nix | Guest artifacts, runner (`microvm-run`), volume creation, the `preStart` and `extraArgsScript` hooks |
| Backend module | Hypervisor, devices, network transport, per-run argument translation |
| Host | Which backend, and host-specific guest settings (CPU model) |
| Templates | Guest applications, services, default resources, shares, seeds, kept state |
| `_namespaces.nix` | pasta network namespace and egress filter, private mount namespace, holder, the one read-only/read-write mapping rule (`bind`), joining a run (`join`) |
| vm-run launcher (bash, `_launcher.nix`) | CLI, workspace/SSH key, seeds, storage, session lifetime, boot wait, completion |

There is no management daemon.

## Evidence

- cedrus builds; the launcher's runners carry `-cpu Skylake-Client-v4`, and
  forge's starts its four virtiofsd in `preStart`.
- The real `offline` runner, started with `VM_RUN_CPUS=3 VM_RUN_MEM=3000M`,
  `-machine accel=tcg -S` appended and QMP queried: 3 vCPUs and
  3,145,728,000 bytes of RAM, over the runner's built-in `-smp`/`-m`.
- `bind` in a throwaway user/mount namespace: a read-only mapping refuses
  writes, read-write accepts them, no staging directory remains. A read-only
  mapping is made read-only on a staging point and then moved into place, so a
  running guest never sees it writable.
- On a host without `/dev/kvm`, `vm-run offline` stops at start with QEMU's
  "failed to initialize kvm" instead of running emulated.

## Remaining gates

A VM outlives a SIGKILLed `vm-run` until `vm-run stop` (owner: stays so).

A guest boot on cedrus: CLI and resources, simultaneous VMs, caller-owned
writes, initial/live read-only mounts, agent/forge state, completion,
disconnected IPv4/IPv6 isolation. A Cloud Hypervisor backend would need its
own runtime argument translation (its runner rejects user networking and
`credentialFiles`).

## Primary references

- [Pinned runner](https://github.com/microvm-nix/microvm.nix/blob/030f2256cafaefee7b3545829b563a4ac86244dc/lib/runner.nix)
- [Pinned QEMU runner](https://github.com/microvm-nix/microvm.nix/blob/030f2256cafaefee7b3545829b563a4ac86244dc/lib/runners/qemu.nix)
- [Upstream options](https://microvm-nix.github.io/microvm.nix/microvm-options.html)
