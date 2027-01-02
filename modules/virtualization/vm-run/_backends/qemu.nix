# QEMU backend: the guest module for hosts whose `programs.vm-run.backend`
# is "qemu" (they set a named `microvm.cpu` in `programs.vm-run.guest`). It
# turns the launcher's per-run values into QEMU arguments, so templates stay
# free of hypervisor details.
{ inputs }:
{
  config,
  lib,
  pkgs,
  vmRunGuest,
  ...
}:
let
  shares = config.vm-run.shares;
in
{
  assertions = [
    {
      # A named model gives every guest on the host the same CPU identity
      # instead of the host's own CPU.
      assertion = !pkgs.stdenv.hostPlatform.isx86_64 || config.microvm.cpu != null;
      message = "vm-run QEMU backend: set a named microvm.cpu model in the host's programs.vm-run.guest.";
    }
  ];
  warnings =
    lib.optional
      (
        !lib.hasInfix "QEMU hangs if memory is exactly 2GB" (
          builtins.readFile (inputs.microvm + "/lib/runners/qemu.nix")
        )
      )
      "_backends/qemu.nix: upstream removed its exact-2-GiB warning; recheck issue #171 and remove the runtime memory guard and this warning when fixed.";

  microvm = {
    hypervisor = "qemu";
    # The host's architecture only: guests always run on KVM (-enable-kvm
    # below). microvm.nix picks the all-architectures qemu whenever
    # microvm.cpu is set (nixos-modules/microvm/options.nix, qemu.package),
    # though a named model of the host's architecture needs only this one.
    qemu.package = config.microvm.vmHostPackages.qemu_kvm;

    # QEMU translates guest traffic to sockets in the filtered namespace
    # (_namespaces.nix). DNS goes through pasta's explicit forwarder.
    interfaces = lib.mkIf config.vm-run.internet [
      {
        type = "user";
        id = "net0";
        inherit (vmRunGuest) mac;
      }
    ];

    # Per-run QEMU arguments, from the environment vm-run sets (see
    # _launcher.nix): the vsock device for SSH, the run's public key as a
    # systemd credential, the shares, the memory, and the CPU count when
    # given (for repeated -smp and -m QEMU takes the later value). They are
    # read when the VM starts, so a launch never evaluates Nix. Devices are
    # the virtio-mmio (`-device`) variants on QEMU's `microvm` machine
    # (x86_64), which has no PCI bus, and PCI ones elsewhere (aarch64's
    # `virt`).
    extraArgsScript =
      let
        bus = if config.microvm.qemu.machine == "microvm" then "device" else "pci";
        shareArgs = share: ''
          args+=" -chardev socket,id=${share.tag},path=${share.socket}"
          args+=" -device vhost-user-fs-${bus},chardev=${share.tag},tag=${share.tag}"
        '';
      in
      "${pkgs.writeShellScript "vm-run-qemu-args" ''
        set -e
        # With a named microvm.cpu the runner leaves out -enable-kvm and
        # asks for accel=kvm:tcg, which falls back to emulation; KVM only,
        # so a host without it fails to start instead.
        args="-enable-kvm"
        args+=" -device vhost-vsock-${bus},guest-cid=$VM_RUN_CID"
        args+=" -fw_cfg name=opt/io.systemd.credentials/vm-run.authorized_keys,file=$VM_RUN_DIR/key.pub"
        ${lib.concatMapStrings shareArgs shares}
        # virtiofsd maps the guest's memory, so it must be a shared
        # file mapping (virtiofsd README, "Running"), of the run's
        # memory size. Shares are not `microvm.shares`, whose memory
        # backend the runner would size when it is built.
        mem=''${VM_RUN_MEM:-${toString config.microvm.mem}M}
        ${lib.optionalString (config.microvm.qemu.machine == "microvm") ''
          # microvm.nix issue #171: at exactly 2 GiB, the initrd and ACPI
          # tables can overlap. Runtime sizing bypasses its build-time warning.
          case $mem in
            2G|2048M)
              echo "vm-run: exactly 2 GiB is affected by microvm.nix issue #171; choose another memory size" >&2
              exit 1 ;;
          esac
        ''}
        args+=" -object memory-backend-memfd,id=vm-run-mem,share=on,size=$mem"
        args+=" -machine memory-backend=vm-run-mem -m $mem"
        if [ -n "''${VM_RUN_CPUS:-}" ]; then args+=" -smp $VM_RUN_CPUS"; fi
        echo "$args"
      ''}";
  };
}
