# VM test: vm-run's bind helper (modules/virtualization/vm-run/_namespaces.nix)
# maps a directory that has mounts below it, as a home on an ephemeral root
# has its kept directories. Root mounts them, as persistence does; the
# unprivileged user then makes a user and mount namespace, as vm-run does,
# which locks the inherited mounts to their parent. The helper must map the
# directory with them, read-write or read-only on every mount, refuse a
# read-only mapping it cannot make read-only throughout, and the launcher's
# lazy unmount must detach the whole mapping. The last subtest maps and unmaps
# in a running VM's namespaces, made and joined by vm-run's own helpers.
{
  pkgs,
  # _namespaces.nix's `bind`, `enter` and `join`.
  vmRunNamespaces,
}:
let
  vmRunBind = vmRunNamespaces.bind;
  user = "alice";
  home = "/home/${user}";
  source = "${home}/source";
  # The helper keeps its staging point in the run directory, two levels
  # above the target, as in vm-run's `<run dir>/work/<name>`.
  run = "${home}/run";
  target = "${run}/work/mapped";

  # Runs a bash script as the user in a new user and mount namespace, where
  # the mounts under the home are locked. Each call makes a fresh namespace,
  # so mappings from an earlier call are gone.
  inNamespace = pkgs.writeShellScript "in-namespace" ''
    exec ${pkgs.util-linux}/bin/runuser -u ${user} -- \
      ${pkgs.util-linux}/bin/unshare --user --map-root-user --mount --propagation private -- \
      ${pkgs.bash}/bin/bash -euo pipefail -c "
        # Fails unless writing FILE fails because its filesystem is read-only.
        refuses_write() {
          if err=\$( { echo changed > \"\$1\"; } 2>&1 ); then
            echo \"\$1 is writable\" >&2; return 1
          fi
          [[ \$err == *'Read-only file system'* ]] || { echo \"\$err\" >&2; return 1; }
        }
        $1"
  '';

  # Stands in for the VM: keeps the run's namespaces alive.
  idleRunner = pkgs.writeShellScript "idle-runner" "exec ${pkgs.coreutils}/bin/sleep infinity";
in
pkgs.testers.runNixOSTest {
  name = "vm-run-mounts";
  # Measured 62 s under KVM; TCG is about four times slower.
  globalTimeout = 300;

  nodes.machine = {
    users.users.${user}.isNormalUser = true;
    systemd.targets.multi-user.wants = [ "network-online.target" ];
  };

  testScript = ''
    import shlex

    def in_namespace(script):
        return machine.succeed("${inNamespace} " + shlex.quote(script))

    machine.wait_for_unit("multi-user.target")

    # source/nested and source/file are writable bind mounts, source/locked a
    # read-only one, all made by root like persistence's kept paths.
    machine.succeed(
        "install -d -o ${user} /persist/data ${source}/nested ${source}/locked ${target}",
        "echo nested > /persist/data/sentinel",
        "echo file > /persist/data/file",
        "echo top > ${source}/sentinel",
        "install -o ${user} /dev/null ${source}/file",
        "chown -R ${user} /persist/data ${home}",
        "mount --bind /persist/data ${source}/nested",
        "mount --bind /persist/data/file ${source}/file",
        "mount --bind -o ro /persist/data ${source}/locked",
    )

    with subtest("a read-write mapping includes the locked mounts and writes through"):
        in_namespace(
            "${vmRunBind} rw ${source} ${target}; "
            "[[ $(cat ${target}/nested/sentinel) == nested ]]; "
            "[[ $(cat ${target}/file) == file ]]; "
            "refuses_write ${target}/locked/sentinel; "
            "echo changed > ${target}/nested/sentinel"
        )
        assert machine.succeed("cat /persist/data/sentinel").strip() == "changed"
        machine.succeed("echo nested > /persist/data/sentinel")

    with subtest("a read-only mapping is read-only on every mount; its staging point is gone"):
        in_namespace(
            "${vmRunBind} ro ${source} ${target}; "
            "[[ $(cat ${target}/nested/sentinel) == nested ]]; "
            "for f in sentinel nested/sentinel file; do refuses_write ${target}/$f; done; "
            "! compgen -G '${run}/bind.*'"
        )

    with subtest("a lazy unmount, as vm-run umount does, detaches the whole mapping"):
        in_namespace(
            "${vmRunBind} ro ${source} ${target}; "
            "umount --lazy ${target}; "
            "if mountpoint -q ${target}; then exit 1; fi; "
            "[[ -z $(ls -A ${target}) ]]"
        )

    with subtest("mount(8) on the old API cannot make submounts read-only: refused, nothing published"):
        out = in_namespace(
            "if LIBMOUNT_FORCE_MOUNT2=always ${vmRunBind} ro ${source} ${target} 2>&1; then exit 1; fi; "
            "if mountpoint -q ${target}; then exit 1; fi; "
            "! compgen -G '${run}/bind.*'"
        )
        assert "could not make every mapped filesystem read-only" in out, out

    with subtest("directories are mapped and unmapped in a running VM's namespaces, as vm-run mount and umount do"):
        machine.wait_for_unit("network-online.target")
        machine.succeed("install -o ${user} /dev/null ${run}/mounts")
        machine.succeed(
            "systemd-run --unit=vm-run-idle --uid=${user} --setenv=VM_RUN_DIR=${run} "
            "${vmRunNamespaces.enter} 127.0.0.1 ${idleRunner}"
        )
        machine.wait_until_succeeds("pgrep -f '^vm-run-holder:${run}'", timeout=60)

        def join(command):
            return machine.succeed(f"runuser -u ${user} -- ${vmRunNamespaces.join} ${run} {command}")

        for mode in ("rw", "ro"):
            join(f"${vmRunBind} {mode} ${source} ${target}")
            assert join("cat ${target}/nested/sentinel").strip() == "nested"
            join("umount --lazy -- ${target}")
            assert join("ls -A ${target}").strip() == ""
  '';
}
