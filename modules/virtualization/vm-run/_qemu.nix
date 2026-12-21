# QEMU launch arguments and CPU policy for vm-run.
{ inputs }:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  shares = config.vm-run.shares;
in
{
  warnings =
    lib.optional
      (
        !lib.hasInfix "QEMU hangs if memory is exactly 2GB" (
          builtins.readFile (inputs.microvm + "/lib/runners/qemu.nix")
        )
      )
      "_qemu.nix: upstream removed its exact-2-GiB warning; recheck issue #171 and remove the runtime memory guard and this warning when fixed.";
  microvm = {
    hypervisor = "qemu";
    # Per-run QEMU arguments, from the environment vm-run sets: the
    # vsock device for SSH, the run's public key as a systemd
    # credential, the shares, the memory, the CPU model, and the CPU
    # count when given (for repeated -cpu, -smp and -m QEMU takes the
    # later value). Devices are the virtio-mmio (`-device`)
    # variants on QEMU's `microvm` machine (x86_64), which has no
    # PCI bus, and PCI ones elsewhere (aarch64's `virt`).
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
        # The guest's CPU model, by host vendor: one of QEMU's named models, so
        # the guest sees the vendor (which KVM passes through anyway) and a name
        # every guest of that model shares, not the host's CPU. Both models are
        # old enough that current CPUs have all their features, and both include
        # the extensions binaries commonly require (AES-NI, PCLMULQDQ). On
        # aarch64, KVM needs the host model ("Named CPU models generally do not
        # work with KVM", QEMU docs/system/arm/cpu-features.rst), which the
        # runner already uses, so nothing is chosen.
        guest_cpu() {
          case $(uname -m) in
            x86_64) ;;
            aarch64) return 0 ;;
            *) echo "vm-run supports x86_64 and aarch64 hosts only" >&2; return 1 ;;
          esac
          local vendor
          vendor=$(awk -F': ' '$1 ~ /^vendor_id/ { print $2; exit }' /proc/cpuinfo)
          case $vendor in
            GenuineIntel) printf 'Skylake-Client-v4' ;;
            AuthenticAMD) printf 'EPYC-v4' ;;
            *) echo "no guest CPU model for vendor '$vendor'" >&2; return 1 ;;
          esac
        }
        cpu=$(guest_cpu)
        args="-device vhost-vsock-${bus},guest-cid=$VM_RUN_CID"
        args+=" -fw_cfg name=opt/io.systemd.credentials/vm-run.authorized_keys,file=$VM_RUN_DIR/key.pub"
        ${lib.concatMapStrings shareArgs shares}
        # virtiofsd maps the guest's memory, so it must be a shared
        # file mapping (virtiofsd README, "Running"), of the run's
        # memory size.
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
        if [ -n "$cpu" ]; then args+=" -cpu $cpu"; fi
        if [ -n "''${VM_RUN_CPUS:-}" ]; then args+=" -smp $VM_RUN_CPUS"; fi
        echo "$args"
      ''}";
  };
}
