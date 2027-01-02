# VM test for post-quantum sops: the host makes its own age key at first
# activation, and sops-update/sops-update-key/os-install give it access to its
# secrets; os-flash makes, grants and copies a host's key when it writes the
# host onto a removable disk. Proton Pass, nixos-anywhere and disko-install
# are replaced by fakes that record how they were called, so the test runs
# offline.
{
  pkgs,
  nixosSops,
  genericBase,
}:
let
  inherit (import ./lib/fakes.nix { inherit pkgs nixosSops genericBase; })
    sshKeys
    keyFile
    hostConfig
    writeGreeting
    sops-tools
    hostFacts
    fakeNix
    ;
  hostFactsFile = pkgs.writeText "host-facts.json" (builtins.toJSON hostFacts);

  # Records its arguments, keeps a copy of the --extra-files tree (deleted by
  # os-install when it exits) and, like the real one, writes the hardware
  # config. Fails after recording when /tmp/fail-install exists.
  fakeNixosAnywhere = pkgs.writeShellScriptBin "nixos-anywhere" ''
    printf '%s\n' "$@" > /tmp/nixos-anywhere-args
    rm -rf /tmp/extra-files
    # The new system's persistent filesystem, as the installer mounts it.
    mkdir -p /mnt/persist
    while [ $# -gt 0 ]; do
      case "$1" in
        --generate-hardware-config) echo "{ }" > "$3" ;;
        --extra-files) cp -a "$2" /tmp/extra-files ;;
      esac
      shift
    done
    [ ! -e /tmp/fail-install ]
  '';
  # With --keep-state, os-install runs commands on the machine it replaces.
  # Here that machine is the admin node itself: commands run locally, except
  # the final reboot, which is only recorded. When /tmp/changed-while-read
  # names a file, the copy then reports it as tar does for a file written
  # while being read (a warning and exit status 1).
  fakeSsh = pkgs.writeShellScriptBin "ssh" ''
    # `ssh -G user@host`: the resolved config, with a known_hosts file that is
    # not ssh's default, as the owner's.
    if [ "$1" = -G ]; then
      echo "hostname ''${2#*@}"
      echo "userknownhostsfile /root/.local/state/ssh/known_hosts"
      exit
    fi
    shift
    printf '%s\n' "$*" >> /tmp/ssh-log
    case "$*" in
      *reboot*) ;;
      "tar -C "*" -cpf "*)
        sh -c "$*" || exit
        if [ -e /tmp/changed-while-read ]; then
          echo "tar: $(cat /tmp/changed-while-read): file changed as we read it" >&2
          exit 1
        fi
        ;;
      *) exec sh -c "$*" ;;
    esac
  '';

  # disko-install as os-flash runs it (as root, through sudo): records its
  # arguments, mounts a tmpfs at its mount point as disko does for a layout
  # with a tmpfs /, copies each --extra-files source there as the real one
  # does (`cp -ar`), writes a file there as nixos-install does for /etc, keeps
  # a copy of the result in /tmp/flashed, then unmounts the mount point and
  # removes it (the real one's cleanupMountPoint). With /tmp/fail-flash it
  # fails before that cleanup, leaving the mount behind.
  fakeDisko = pkgs.writeShellScriptBin "disko-install" ''
    set -eu
    printf '%s\n' "$@" > /tmp/disko-install-args
    rm -rf /tmp/flashed
    while [ $# -gt 0 ]; do
      case "$1" in
        --mount-point)
          mountPoint=$2
          mount -t tmpfs fake-disko "$mountPoint"
          shift
          ;;
        --extra-files)
          mkdir -p "$mountPoint/$(dirname "$3")"
          cp -ar "$2" "$mountPoint/$3"
          shift 2
          ;;
      esac
      shift
    done
    # nixos-install's rule (nixos-install.sh): every directory from the
    # mount point up lets others read and enter it.
    dir=$(realpath "$mountPoint")
    while [ "$dir" != / ]; do
      mode=$(stat -c %a "$dir")
      if [ "''${mode: -1}" -lt 5 ]; then
        echo "path $dir should have permissions 755, but had permissions $mode" >&2
        exit 1
      fi
      dir=$(dirname "$dir")
    done
    mkdir -p "$mountPoint/etc"
    touch "$mountPoint/etc/written-by-install"
    cp -a "$mountPoint" /tmp/flashed
    [ ! -e /tmp/fail-flash ]
    if mountpoint -q "$mountPoint"; then
      umount -R "$mountPoint"
    fi
    rmdir "$mountPoint"
  '';
  os-flash = pkgs.callPackage ../packages/os/os-flash.nix {
    disko = fakeDisko;
    inherit sops-tools;
  };

  os-install = pkgs.callPackage ../packages/os/os-install.nix {
    nixos-anywhere = fakeNixosAnywhere;
    # The fake ssh, with the real ssh-keygen.
    openssh = pkgs.symlinkJoin {
      name = "openssh-with-fake-ssh";
      paths = [
        fakeSsh
        pkgs.openssh
      ];
    };
    inherit sops-tools;
  };
in
pkgs.testers.runNixOSTest {
  name = "sops-pq";
  # Passing runs take about 32 s of VM time; a hang fails with a traceback
  # instead of running for the default hour.
  globalTimeout = 120;

  nodes.host = {
    imports = [ hostConfig ];
    environment.systemPackages = [ pkgs.age ];
  };

  nodes.admin = {
    environment.systemPackages = [
      sops-tools
      os-install
      os-flash
      pkgs.age
      pkgs.sops
      pkgs.git
      pkgs.yq-go
      pkgs.jq
    ];
    programs.ssh.extraConfig = ''
      StrictHostKeyChecking no
      UserKnownHostsFile /dev/null
    '';
    # Disks for os-flash: a USB stick (/dev/sda) it may write, and a virtio
    # disk (/dev/vdb) it must refuse. The stick is QEMU's null block driver
    # (reads zeros, ignores writes): the fake disko-install never writes it.
    virtualisation.emptyDiskImages = [ 64 ];
    # Emulation without the F flag, which os-flash refuses for an aarch64
    # host (it cannot run inside the new root).
    boot.binfmt.emulatedSystems = [ "aarch64-linux" ];
    virtualisation.qemu.options = [
      "-device qemu-xhci,id=xhci"
      "-blockdev driver=null-co,node-name=stick,size=1073741824"
      "-device usb-storage,bus=xhci.0,drive=stick"
    ];
  };

  testScript = ''
    import json

    hostkey = "root@host:${keyFile}"

    def sops_yaml():
        return admin.succeed("cat /root/repo/.sops.yaml")

    def rule_aliases(i):
        return admin.succeed(f"yq '.creation_rules[{i}].key_groups[0].age[] | alias' /root/repo/.sops.yaml").split()

    def file_recipients(f):
        out = admin.succeed(f"yq -o json '.sops.age' /root/repo/{f}")
        return [r["recipient"] for r in json.loads(out)]

    def decrypts(key, f):
        return admin.execute(f"SOPS_AGE_KEY_FILE={key} sops -d /root/repo/{f}")[0] == 0

    def deliver_and_activate():
        admin.succeed("scp /root/repo/secrets/host.yaml root@host:/etc/test-secrets/host.yaml")
        host.succeed("/run/current-system/activate")
        return host.succeed("cat /run/secrets/greeting").strip()

    def no_key_left():
        # The admin key's file is unlinked and no process has it open any more.
        admin.fail("ls /dev/shm | grep sops-admin")
        admin.fail("ls -l /proc/[0-9]*/fd 2>/dev/null | grep sops-admin")

    start_all()

    with subtest("host makes its own post-quantum key at first boot"):
        host.wait_for_unit("multi-user.target")
        host.succeed("mkdir -p /etc/test-secrets")
        host.succeed("test \"$(stat -c %a:%U ${keyFile})\" = 600:root")
        host.succeed("grep -q '^AGE-SECRET-KEY-PQ-1' ${keyFile}")
        host.succeed("test \"$(stat -c %a ${keyFile}.pub)\" = 644")
        host.succeed("test \"$(cat ${keyFile}.pub)\" = \"$(age-keygen -y ${keyFile})\"")
        host.succeed("grep -q '^age1pq1' ${keyFile}.pub")
        host.succeed("runuser -u nobody -- cat ${keyFile}.pub")
        host.fail("runuser -u nobody -- cat ${keyFile}")
        # At first boot the key exists before sops-nix starts installing secrets.
        host.succeed(
            "made=$(journalctl -b -o cat | grep -n -m1 -F 'generate-pq-age-key: made ${keyFile}' | cut -d: -f1); "
            "setup=$(journalctl -b -o cat | grep -n -m1 'setting up secrets' | cut -d: -f1); "
            "[ -n \"$made\" ] && [ -n \"$setup\" ] && [ \"$made\" -lt \"$setup\" ]"
        )

    with subtest("missing secrets don't stop the host; the key survives reboot and reactivation"):
        host.fail("test -e /run/secrets/greeting")
        host.wait_for_unit("sshd.service")
        before = host.succeed("sha256sum ${keyFile}")
        host.execute("/run/current-system/activate")
        host.shutdown()
        host.start()
        host.wait_for_unit("multi-user.target")
        assert host.succeed("sha256sum ${keyFile}") == before, "key changed"

    with subtest("an empty recipient file is rewritten at activation"):
        host.succeed("truncate -s 0 ${keyFile}.pub")
        host.execute("/run/current-system/activate")
        host.succeed("test \"$(cat ${keyFile}.pub)\" = \"$(age-keygen -y ${keyFile})\"")

    with subtest("admin repo: files created with the admin key from Proton Pass"):
        admin.succeed("install -d -m 700 /root/.ssh && install -m 600 ${sshKeys.snakeOilEd25519PrivateKey} /root/.ssh/id_ed25519")
        admin.succeed("age-keygen -pq -o /root/admin.txt")
        admin.succeed(
            "mkdir -p /root/repo/secrets && cd /root/repo && git init -q && "
            "printf 'keys:\\n  - &yuxqiu %s\\ncreation_rules:\\n"
            "  - path_regex: secrets/host\\\\.yaml$\\n    key_groups:\\n      - age:\\n          - *yuxqiu\\n"
            "  - path_regex: secrets/other\\\\.yaml$\\n    key_groups:\\n      - age:\\n          - *yuxqiu\\n'"
            " \"$(age-keygen -y /root/admin.txt)\" > .sops.yaml"
        )
        for f in ["host", "other"]:
            admin.succeed(f"cd /root/repo && SOPS_EDITOR=${writeGreeting} sops-update admin secrets/{f}.yaml")
        assert decrypts("/root/admin.txt", "secrets/host.yaml")
        no_key_left()
        # Once for each of the two runs, however often sops reads it.
        assert admin.succeed("cat /tmp/pass-log").splitlines() == ["sops key age-admin"] * 2

    with subtest("add: only the rule matching the file gets the host key; data key rotated"):
        other_before = admin.succeed("sha256sum /root/repo/secrets/other.yaml")
        mac_before = admin.succeed("yq '.sops.mac' /root/repo/secrets/host.yaml")
        admin.succeed(f"cd /root/repo && sops-update-key add admin {hostkey} secrets/host.yaml")
        assert rule_aliases(0) == ["yuxqiu", "host"], rule_aliases(0)
        assert rule_aliases(1) == ["yuxqiu"], rule_aliases(1)
        host_pub = host.succeed("cat ${keyFile}.pub").strip()
        assert sorted(file_recipients("secrets/host.yaml")) == sorted(
            [admin.succeed("age-keygen -y /root/admin.txt").strip(), host_pub]
        )
        assert admin.succeed("yq '.sops.mac' /root/repo/secrets/host.yaml") != mac_before, "data key not rotated"
        assert admin.succeed("sha256sum /root/repo/secrets/other.yaml") == other_before, "other file changed"
        no_key_left()

    with subtest("the host decrypts after redeploy"):
        assert deliver_and_activate() == "hello"

    with subtest("refusals leave .sops.yaml unchanged"):
        before = sops_yaml()
        # age 1.4 makes post-quantum keys by default; -pq=false makes a classic one.
        admin.succeed("age-keygen -pq=false -o /root/classic.txt && age-keygen -pq -o /root/stranger.txt")
        admin.succeed("touch /root/repo/secrets/none.yaml")
        for cmd, why in [
            (f"add admin {hostkey} secrets/host.yaml", "already in the rule"),
            ("add admin /root/classic.txt secrets/host.yaml", "Not a post-quantum age key"),
            ("add admin admin secrets/none.yaml", "No .sops.yaml rule matches"),
            ("remove admin admin secrets/other.yaml", "last key"),
            ("add admin /root/stranger.txt secrets/host.yaml", "already named &host"),
            ("add /root/stranger.txt /root/stranger.txt secrets/other.yaml", "restored"),
            # A remote key that cannot read the file.
            (f"add {hostkey} {hostkey} secrets/other.yaml", "restored"),
            ("replace admin /root/stranger.txt secrets/none.yaml", "No .sops.yaml rule matches"),
            ("replace admin /root/stranger.txt secrets/other.yaml", "no key named &other"),
            (f"replace admin {hostkey} secrets/host.yaml", "already in the rule"),
            ("replace /root/stranger.txt /root/stranger.txt secrets/host.yaml", "restored"),
        ]:
            out = admin.fail(f"cd /root/repo && sops-update-key {cmd} 2>&1")
            assert why in out, f"{cmd}: {out}"
            assert sops_yaml() == before, f".sops.yaml changed by: {cmd}"
        no_key_left()

    with subtest("Ctrl-C while re-encrypting restores .sops.yaml"):
        before = sops_yaml()
        file_before = admin.succeed("sha256sum /root/repo/secrets/host.yaml")
        # sops waits for someone to write the decrypt key into the pipe.
        admin.succeed("mkfifo /root/pipe.txt")
        admin.succeed(
            "cd /root/repo; (setsid env --default-signal=INT sh -c 'echo $$ > /tmp/pid; "
            f"exec sops-update-key remove /root/pipe.txt {hostkey} secrets/host.yaml' || true; touch /tmp/ended) >/dev/null 2>&1 </dev/null &"
        )
        admin.wait_until_fails("grep -q '&host' /root/repo/.sops.yaml", timeout=60)
        admin.succeed("kill -INT -- -$(cat /tmp/pid)")
        admin.wait_for_file("/tmp/ended", timeout=60)
        assert sops_yaml() == before, sops_yaml()
        assert admin.succeed("sha256sum /root/repo/secrets/host.yaml") == file_before

    with subtest("remote decrypt key: remove the admin key using the host's key"):
        admin.succeed(f"cd /root/repo && sops-update-key remove {hostkey} admin secrets/host.yaml")
        assert rule_aliases(0) == ["host"], rule_aliases(0)
        assert "&yuxqiu" in sops_yaml(), "admin key dropped though other.yaml still uses it"
        assert not decrypts("/root/admin.txt", "secrets/host.yaml")
        assert deliver_and_activate() == "hello"

    with subtest("add the admin key back, reusing its existing name"):
        admin.succeed(f"cd /root/repo && sops-update-key add {hostkey} admin secrets/host.yaml")
        assert rule_aliases(0) == ["host", "yuxqiu"], rule_aliases(0)
        assert decrypts("/root/admin.txt", "secrets/host.yaml")
        no_key_left()

    with subtest("a key can remove itself"):
        admin.succeed("age-keygen -pq -o /root/temp.txt && cp /root/repo/secrets/host.yaml /root/repo/secrets/temp.yaml")
        admin.succeed(
            "cd /root/repo && yq -i '.creation_rules += [{\"path_regex\": \"secrets/temp\\\\.yaml$\", "
            "\"key_groups\": [{\"age\": [\"_\"]}]}] | .creation_rules[-1].key_groups[0].age[0] alias = \"yuxqiu\"' .sops.yaml"
        )
        admin.succeed("cd /root/repo && sops-update-key add admin /root/temp.txt secrets/temp.yaml")
        assert decrypts("/root/temp.txt", "secrets/temp.yaml")
        admin.succeed("cd /root/repo && sops-update-key remove /root/temp.txt /root/temp.txt secrets/temp.yaml")
        assert not decrypts("/root/temp.txt", "secrets/temp.yaml")
        assert decrypts("/root/admin.txt", "secrets/temp.yaml")
        assert "&temp" not in sops_yaml(), "unused key left in keys"

    with subtest("os-install: checks before wiping"):
        admin.succeed("mkdir -p /root/flake/profiles/hosts/newhost /root/fakebin && ln -s ${fakeNix}/bin/nix /root/fakebin/nix")
        admin.succeed("cp ${hostFactsFile} /root/host-facts.json")
        out = admin.fail("cd /root/flake && os-install newhost root@1.0.0.9 2>&1")
        assert "secrets/newhost.yaml" in out, out
        admin.fail("test -e /tmp/nixos-anywhere-args")
        admin.succeed(
            "cd /root/flake && "
            "printf 'keys:\\n  - &yuxqiu %s\\ncreation_rules:\\n"
            "  - path_regex: profiles/hosts/newhost/secrets/newhost\\\\.yaml$\\n    key_groups:\\n      - age:\\n          - *yuxqiu\\n'"
            " \"$(age-keygen -y /root/admin.txt)\" > .sops.yaml && mkdir -p profiles/hosts/newhost/secrets && "
            "SOPS_EDITOR=${writeGreeting} sops-update admin profiles/hosts/newhost/secrets/newhost.yaml"
        )

    def flake_state():
        return admin.succeed("cd /root/flake && sha256sum .sops.yaml profiles/hosts/newhost/secrets/newhost.yaml")

    def os_install(args):
        return f"cd /root/flake && PATH=/root/fakebin:$PATH os-install newhost root@1.0.0.9 {args}"

    with subtest("os-install: refuses targets that are not public addresses"):
        before = flake_state()
        for target, why in [
            ("root@10.0.0.9", "not a public address"),
            ("root@100.100.1.2", "not a public address"),
            ("root@host.example.ts.net", "does not resolve"),
        ]:
            out = admin.fail(f"cd /root/flake && PATH=/root/fakebin:$PATH os-install newhost {target} 2>&1")
            assert why in out, out
        admin.fail("test -e /tmp/nixos-anywhere-args")
        assert flake_state() == before, ".sops.yaml or the secrets changed"
        admin.succeed("test -z \"$(ls /dev/shm | grep os-install)\"")

    with subtest("os-install: refuses a host whose user would get no password"):
        before = flake_state()
        admin.succeed("jq '.secretsNeededForUsers = [\"alice-password\"]' ${hostFactsFile} > /root/host-facts.json")
        out = admin.fail(os_install("2>&1"))
        assert "alice-password" in out and "no password" in out, out
        admin.fail("test -e /tmp/nixos-anywhere-args")
        assert flake_state() == before, ".sops.yaml or the secrets changed"
        admin.succeed("test -z \"$(ls /dev/shm | grep os-install)\"")
        # A secret the file has passes.
        admin.succeed("jq '.secretsNeededForUsers = [\"greeting\"]' ${hostFactsFile} > /root/host-facts.json")

    with subtest("os-install: a failed install restores .sops.yaml and the secrets"):
        before = flake_state()
        admin.succeed("touch /tmp/fail-install")
        out = admin.fail(os_install("2>&1"))
        assert "restored .sops.yaml" in out, out
        # The fake wrote the hardware config before failing, like the real
        # one would; the next install should generate it again.
        admin.succeed("rm /tmp/fail-install /root/flake/profiles/hosts/newhost/_hardware-configuration.nix")
        assert flake_state() == before, "flake files changed by a failed install"
        admin.succeed("test -z \"$(ls /dev/shm | grep os-install)\"")
        no_key_left()

    with subtest("os-install: the host key is made here, granted, and injected"):
        admin.succeed("mkdir -p /root/.local/state/ssh && echo '1.0.0.9 ${sshKeys.snakeOilEd25519PublicKey}' > /root/.local/state/ssh/known_hosts")
        out = admin.succeed(os_install("--build-on remote"))
        args = admin.succeed("cat /tmp/nixos-anywhere-args").split()
        assert args[:3] == [
            "--generate-hardware-config", "nixos-generate-config",
            "profiles/hosts/newhost/_hardware-configuration.nix",
        ], args
        assert args[3] == "--extra-files" and args[4].startswith("/dev/shm/os-install."), args
        assert args[5:] == ["--flake", ".#newhost", "--target-host", "root@1.0.0.9", "--build-on", "remote"], args
        # The injected tree holds the key at the host's sops.age.keyFile.
        injected = "/tmp/extra-files${keyFile}"
        admin.succeed(f"test \"$(stat -c %a {injected})\" = 600")
        admin.succeed(f"grep -q '^AGE-SECRET-KEY-PQ-1' {injected}")
        pub = admin.succeed(f"age-keygen -y {injected}").strip()
        assert pub in admin.succeed("cat /root/flake/.sops.yaml"), "key not granted"
        admin.succeed(f"cd /root/flake && SOPS_AGE_KEY_FILE={injected} sops -d profiles/hosts/newhost/secrets/newhost.yaml | grep -q hello")
        # The local copy is gone; the install output says what to commit.
        admin.succeed("test -z \"$(ls /dev/shm | grep os-install)\"")
        assert "Commit .sops.yaml" in out, out
        admin.fail("grep -q 1.0.0.9 /root/.local/state/ssh/known_hosts")
        no_key_left()

    with subtest("os-install: a reinstall keeps the hardware config, evaluates the host first and replaces its key"):
        first = pub
        admin.succeed(os_install(""))
        args = admin.succeed("cat /tmp/nixos-anywhere-args").split()
        second = admin.succeed(f"age-keygen -y {injected}").strip()
        assert second != first, "reinstall reused the old key"
        yaml = admin.succeed("cat /root/flake/.sops.yaml")
        assert second in yaml and first not in yaml, yaml
        admin.succeed(f"cd /root/flake && SOPS_AGE_KEY_FILE={injected} sops -d profiles/hosts/newhost/secrets/newhost.yaml | grep -q hello")
        assert args[0] == "--extra-files" and args[2:] == ["--flake", ".#newhost", "--target-host", "root@1.0.0.9"], args
        admin.succeed("grep -q 'nixosConfigurations.newhost.config.system.build.toplevel.drvPath' /tmp/nix-args")

    # The key granted by the reinstall above; the fake nixos-anywhere clears
    # its copy of the injected tree on every run.
    granted = "/root/granted-key"
    admin.succeed(f"cp {injected} {granted}")

    def keep_state():
        # The replaced machine: kept paths (one owned by another user), its
        # host key, and the granted key in its kept directory.
        admin.succeed("rm -rf /mnt/persist /persist /var/lib/newhost-sops")
        admin.succeed(
            "jq '.storage = {mountPoint: \"/persist\", fileSystem: null} | .keyFile = \"/var/lib/newhost-sops/key.txt\""
            " | .keptPaths = [\"/var/lib/kept-state\", \"/etc/kept-file\", \"/etc/ssh/ssh_host_ed25519_key\", \"/var/lib/newhost-sops\"]'"
            " ${hostFactsFile} > /root/host-facts.json"
        )
        admin.succeed("mkdir -p /var/lib/kept-state && echo data > /var/lib/kept-state/file && chown -R nobody:nogroup /var/lib/kept-state && chmod 640 /var/lib/kept-state/file")
        admin.succeed("echo kept > /etc/kept-file && (test -e /etc/ssh/ssh_host_ed25519_key || echo hostkey > /etc/ssh/ssh_host_ed25519_key)")
        admin.succeed(f"install -D -m 600 {granted} /var/lib/newhost-sops/key.txt")
        admin.succeed("echo '1.0.0.9 ${sshKeys.snakeOilEd25519PublicKey}' > /root/.local/state/ssh/known_hosts && rm -f /tmp/nixos-anywhere-args /tmp/ssh-log")

    with subtest("os-install --keep-state: kept state and the existing key move to the new system"):
        keep_state()
        before = flake_state()
        out = admin.succeed(os_install("--keep-state"))
        args = admin.succeed("cat /tmp/nixos-anywhere-args").split()
        assert "--extra-files" not in args and args[:2] == ["--phases", "kexec,disko,install"], args
        assert flake_state() == before, ".sops.yaml or the secrets changed"
        admin.succeed("grep -x data /mnt/persist/var/lib/kept-state/file")
        admin.succeed("test \"$(stat -c %U:%a /mnt/persist/var/lib/kept-state/file)\" = nobody:640")
        admin.succeed("grep -x kept /mnt/persist/etc/kept-file")
        admin.succeed(f"cmp {granted} /mnt/persist/var/lib/newhost-sops/key.txt")
        admin.succeed("cd /root/flake && SOPS_AGE_KEY_FILE=/mnt/persist/var/lib/newhost-sops/key.txt sops -d profiles/hosts/newhost/secrets/newhost.yaml | grep -q hello")
        admin.succeed("grep -qx 'systemctl reboot' /tmp/ssh-log")
        # The host key was kept, so its known_hosts entry stays.
        admin.succeed("grep -q 1.0.0.9 /root/.local/state/ssh/known_hosts")
        assert ".sops.yaml is unchanged" in out, out
        admin.succeed("test -z \"$(ls /dev/shm | grep os-install)\"")

    with subtest("os-install --keep-state: a host key that is a link into the storage is copied as a file"):
        keep_state()
        admin.succeed("mkdir -p /persist && mount -t tmpfs none /persist")
        admin.succeed("cp -a --parents /var/lib/kept-state /etc/kept-file /var/lib/newhost-sops /persist")
        admin.succeed("mv /etc/ssh/ssh_host_ed25519_key /root/host-key && install -D -m 600 /root/host-key /persist/etc/ssh/ssh_host_ed25519_key")
        admin.succeed("ln -s /persist/etc/ssh/ssh_host_ed25519_key /etc/ssh/ssh_host_ed25519_key")
        admin.succeed(os_install("--keep-state"))
        admin.succeed("test ! -L /mnt/persist/etc/ssh/ssh_host_ed25519_key && cmp /root/host-key /mnt/persist/etc/ssh/ssh_host_ed25519_key")
        admin.succeed("umount /persist && mv -f /root/host-key /etc/ssh/ssh_host_ed25519_key")

    with subtest("os-install --keep-state: a log written while it is copied is kept as read"):
        keep_state()
        admin.succeed("echo var/log/journal/x/system.journal > /tmp/changed-while-read")
        out = admin.succeed(os_install("--keep-state"))
        admin.succeed("rm /tmp/changed-while-read")
        assert "Logs changed while being copied" in out, out
        admin.succeed("test -e /tmp/nixos-anywhere-args")

    with subtest("os-install --keep-state: other state written while it is copied stops it"):
        keep_state()
        admin.succeed("echo var/lib/kept-state/file > /tmp/changed-while-read")
        out = admin.fail(os_install("--keep-state 2>&1"))
        admin.succeed("rm /tmp/changed-while-read")
        assert "var/lib/kept-state/file" in out and "nothing was wiped" in out, out
        admin.fail("test -e /tmp/nixos-anywhere-args")

    with subtest("os-install --keep-state: a failure after nixos-anywhere started keeps the kept state"):
        keep_state()
        before = flake_state()
        admin.succeed("touch /tmp/fail-install")
        out = admin.fail(os_install("--keep-state 2>&1"))
        admin.succeed("rm /tmp/fail-install")
        archive = admin.succeed("ls /dev/shm/os-install-newhost-state.*.tar").strip()
        assert archive in out and "may be wiped" in out, out
        admin.succeed(f"test \"$(stat -c %a {archive})\" = 600")
        admin.succeed(f"tar -xOf {archive} var/lib/newhost-sops/key.txt | cmp - {granted}")
        admin.succeed(f"tar -tf {archive} | grep -qx var/lib/kept-state/file")
        assert flake_state() == before, ".sops.yaml or the secrets changed"
        admin.succeed(f"rm {archive} && test -z \"$(ls /dev/shm | grep '^os-install\\.')\"")

    with subtest("os-install --keep-state: refuses before wiping"):
        keep_state()
        before = flake_state()
        admin.succeed("rm /etc/kept-file")
        out = admin.fail(os_install("--keep-state 2>&1"))
        assert "kept paths missing" in out and "/etc/kept-file" in out, out
        admin.fail("test -e /tmp/nixos-anywhere-args")
        keep_state()
        admin.succeed("rm /var/lib/newhost-sops/key.txt && (umask 077 && age-keygen -pq -o /var/lib/newhost-sops/key.txt)")
        out = admin.fail(os_install("--keep-state 2>&1"))
        assert "has no access" in out, out
        admin.fail("test -e /tmp/nixos-anywhere-args")
        assert flake_state() == before, ".sops.yaml or the secrets changed"
        admin.succeed("test -z \"$(ls /dev/shm | grep os-install)\"")

    with subtest("os-install: on a host with an ephemeral root the injected key is on the storage"):
        admin.succeed("jq '.storage = {mountPoint: \"/persist\", fileSystem: null}' ${hostFactsFile} > /root/host-facts.json")
        admin.succeed(os_install(""))
        admin.succeed("grep -q '^AGE-SECRET-KEY-PQ-1' /tmp/extra-files/persist${keyFile}")
        admin.fail("test -e /tmp/extra-files${keyFile}")

    def os_flash(disk, answer="sda"):
        return f"cd /root/flake && echo {answer} | PATH=/root/fakebin:$PATH os-flash newhost {disk}"

    def recipients_in_flake():
        return int(admin.succeed("cd /root/flake && yq '.sops.age | length' profiles/hosts/newhost/secrets/newhost.yaml"))

    with subtest("os-flash: completion offers hosts, then the USB stick but not the virtio disk"):
        out = admin.succeed("cd /root/flake && os-flash __complete \"\"")
        assert "newhost\t" in out, out
        out = admin.succeed("cd /root/flake && os-flash __complete newhost \"\"")
        assert out.startswith("/dev/sda\t"), out
        assert "/dev/vdb" not in out, out

    with subtest("os-flash: refusals change nothing"):
        admin.succeed("rm -f /tmp/disko-install-args")
        admin.succeed("cp ${hostFactsFile} /root/host-facts.json")
        before = flake_state()
        for disk, answer, why in [
            ("/dev/nonexistent", "x", "does not exist"),
            ("/etc/hostname", "x", "not a block device"),
            ("/dev/vdb", "vdb", "neither a USB disk nor an SD/MMC card"),
            ("/dev/sda", "sdb", "the answer was not sda"),
        ]:
            out = admin.fail(os_flash(disk, answer) + " 2>&1")
            assert why in out, out
        for facts, why in [
            (".diskoDisks = [\"a\", \"b\"]", "exactly one disk"),
            (".secretsNeededForUsers = [\"alice-password\"]", "no password"),
            (".system = \"riscv64-linux\"", "no binfmt_misc emulation"),
            (".system = \"aarch64-linux\"", "not registered with the F flag"),
        ]:
            admin.succeed(f"jq '{facts}' ${hostFactsFile} > /root/host-facts.json")
            out = admin.fail(os_flash("/dev/sda") + " 2>&1")
            assert why in out, out
        admin.succeed("cp ${hostFactsFile} /root/host-facts.json")
        admin.fail("test -e /tmp/disko-install-args")
        assert flake_state() == before, ".sops.yaml or the secrets changed"
        admin.succeed("test -z \"$(ls /dev/shm | grep os-flash)\"")

    with subtest("os-flash: a failed flash restores .sops.yaml and the secrets"):
        before = flake_state()
        admin.succeed("touch /tmp/fail-flash")
        out = admin.fail(os_flash("/dev/sda") + " 2>&1")
        assert "restored .sops.yaml" in out, out
        # The install root, left mounted by the failed install, is unmounted.
        admin.fail("findmnt -n -S fake-disko")
        admin.succeed("rm /tmp/fail-flash")
        assert flake_state() == before, "flake files changed by a failed flash"
        admin.succeed("test -z \"$(ls /dev/shm | grep os-flash)\"")
        no_key_left()

    with subtest("os-flash: the host key is made here, granted in place of the old one, and copied onto the disk"):
        out = admin.succeed(os_flash("/dev/sda"))
        args = admin.succeed("cat /tmp/disko-install-args").splitlines()
        assert args[:5] == ["--flake", "path:/nix/store/fake-flake#newhost", "--disk", "sd", "/dev/sda"], args
        assert args[5] == "--mount-point" and args[6].startswith("/dev/shm/os-flash-root."), args
        assert args[7] == "--extra-files" and args[8].startswith("/dev/shm/os-flash.") and args[8].endswith("/var/lib/sops-nix"), args
        assert args[9:] == ["/var/lib/sops-nix"], args
        # The install root was a tmpfs: what the install wrote there is gone.
        admin.succeed("test -e /tmp/flashed/etc/written-by-install")
        admin.fail("findmnt -n -S fake-disko")
        flashed = "/tmp/flashed${keyFile}"
        admin.succeed(f"test \"$(stat -c %a:%U {flashed})\" = 600:root")
        admin.succeed("test \"$(stat -c %a:%U /tmp/flashed/var/lib/sops-nix)\" = 755:root")
        admin.succeed(f"grep -q '^AGE-SECRET-KEY-PQ-1' {flashed}")
        pub = admin.succeed(f"age-keygen -y {flashed}").strip()
        assert pub == admin.succeed(f"cat {flashed}.pub").strip(), "stale .pub"
        assert pub in admin.succeed("cat /root/flake/.sops.yaml"), "key not granted"
        # The admin key and the new host key; the previous host key is gone.
        assert recipients_in_flake() == 2, recipients_in_flake()
        admin.succeed(f"cd /root/flake && SOPS_AGE_KEY_FILE={flashed} sops -d profiles/hosts/newhost/secrets/newhost.yaml | grep -q hello")
        admin.succeed("test -z \"$(ls /dev/shm | grep os-flash)\"")
        assert "Commit .sops.yaml" in out, out
        no_key_left()

    with subtest("os-flash: on a host with an ephemeral root the key goes on the storage"):
        admin.succeed("jq '.storage = {mountPoint: \"/persist\", fileSystem: null}' ${hostFactsFile} > /root/host-facts.json")
        admin.succeed(os_flash("/dev/sda"))
        args = admin.succeed("cat /tmp/disko-install-args").splitlines()
        assert args[9:] == ["/persist/var/lib/sops-nix"], args
        admin.succeed("grep -q '^AGE-SECRET-KEY-PQ-1' /tmp/flashed/persist${keyFile}")
        admin.fail("test -e /tmp/flashed${keyFile}")
  '';
}
