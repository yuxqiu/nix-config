# Cloud Hypervisor backend for vm-run templates. Including it selects CH.
{ inputs }:
{
  config,
  lib,
  pkgs,
  ...
}:
{
  warnings =
    lib.optional
      (
        let
          runner = builtins.readFile (inputs.microvm + "/lib/runners/cloud-hypervisor.nix");
        in
        lib.hasInfix "VM_RUN_CPUS" runner || lib.hasInfix "VM_RUN_MEM" runner
      )
      "_backends/cloud-hypervisor.nix: upstream now references launch sizing; review and remove the sizing wrapper and this warning when upstream handles it.";
  microvm = {
    hypervisor = lib.mkForce "cloud-hypervisor";
    # Let the runner enable shared memory and attach the same sockets
    # vm-run serves. The launcher owns the virtiofsd processes.
    shares = config.vm-run.shares;
    cloud-hypervisor.extraArgs = [
      "--platform"
      "system_uuid=${config.microvm.machineId}"
    ];
    # microvm.nix emits each option once with build-time values. CH's
    # CLI rejects duplicates, so replace just the requested fields.
    cloud-hypervisor.package =
      (pkgs.writeShellApplication {
        name = "cloud-hypervisor";
        text = ''
          args=("$@")
          cpus_seen=0
          memory_seen=0
          option=
          for ((i=0; i<''${#args[@]}; i++)); do
            if [[ ''${args[i]} == --* ]]; then option=''${args[i]}; fi
            case ''${args[i]} in
              --cpus)
                cpus_seen=$((cpus_seen + 1))
                value=''${args[i+1]}
                if [[ -n ''${VM_RUN_CPUS:-} ]]; then
                  [[ $value =~ ^boot=[0-9]+(,.*)?$ ]] || {
                    echo "vm-run: upstream CPU arguments changed" >&2; exit 1;
                  }
                  args[i+1]="boot=$VM_RUN_CPUS''${BASH_REMATCH[1]}"
                fi ;;
              --memory)
                memory_seen=$((memory_seen + 1))
                value=''${args[i+1]}
                if [[ -n ''${VM_RUN_MEM:-} ]]; then
                  [[ $value =~ (^|,)size=[0-9]+[MG](,|$) ]] || {
                    echo "vm-run: upstream memory arguments changed" >&2; exit 1;
                  }
                  args[i+1]=''${value/"''${BASH_REMATCH[0]}"/"''${BASH_REMATCH[1]}size=$VM_RUN_MEM''${BASH_REMATCH[2]}"}
                fi ;;
              *)
                # CH validates queues against boot vCPUs (config.rs):
                # one per disk, and at most one RX/TX pair per vCPU,
                # remain valid when reducing the CPU count.
                value=''${args[i]}
                if [[ -n ''${VM_RUN_CPUS:-} &&
                      $value =~ (^|,)num_queues=([0-9]+)(,|$) ]] &&
                   [[ $option == --disk || $option == --net ]]; then
                  if [[ $option == --disk ]] && (( BASH_REMATCH[2] > VM_RUN_CPUS )); then
                    args[i]=''${value/"''${BASH_REMATCH[0]}"/"''${BASH_REMATCH[1]}num_queues=1''${BASH_REMATCH[3]}"}
                  elif [[ $option == --net ]] && (( BASH_REMATCH[2] > 2 * VM_RUN_CPUS )); then
                    args[i]=''${value/"''${BASH_REMATCH[0]}"/"''${BASH_REMATCH[1]}num_queues=$((2 * VM_RUN_CPUS))''${BASH_REMATCH[3]}"}
                  fi
                fi ;;
            esac
          done
          [[ $cpus_seen == 1 && $memory_seen == 1 ]] || {
            echo "vm-run: expected one CPU and one memory argument" >&2; exit 1;
          }
          exec ${pkgs.cloud-hypervisor}/bin/cloud-hypervisor "''${args[@]}"
        '';
      }).overrideAttrs
        (_: {
          inherit (pkgs.cloud-hypervisor) version;
        });
    extraArgsScript = lib.mkForce (
      toString (
        pkgs.writeShellScript "vm-run-cloud-args" ''
          echo "--vsock cid=$VM_RUN_CID,socket=guest.vsock"
        ''
      )
    );
  };

  # The launcher puts only the public key in this directory.
  vm-run.shares = [
    {
      tag = "auth";
      source = "$VM_RUN_DIR/auth";
      mountPoint = "/run/vm-run-auth";
      readOnly = true;
    }
  ];
  systemd.services.vm-run-authorized-keys = {
    unitConfig.RequiresMountsFor = "/run/vm-run-auth";
    serviceConfig.ImportCredential = lib.mkForce [ ];
    script = lib.mkForce ''
      install -D -m 0444 /run/vm-run-auth/authorized_keys \
        /etc/ssh/authorized_keys.d/${config.vm-run.user}
    '';
  };
}
