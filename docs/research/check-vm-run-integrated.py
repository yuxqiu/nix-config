#!/usr/bin/env python3
"""Exercise vm-run against a disposable rootless libvirt session."""

import argparse
import json
import os
import select
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import uuid
import xml.etree.ElementTree as ET
from pathlib import Path

import libvirt

DEADLINE = 60  # Same bounded operations/boot policy as vm-run.


def run(*words, **kwargs):
    try:
        return subprocess.run(
            [str(word) for word in words],
            text=True,
            check=True,
            timeout=DEADLINE,
            **kwargs,
        )
    except subprocess.CalledProcessError as error:
        if error.stderr:
            print(error.stderr, file=sys.stderr)
        raise


def wait_exit(descriptors):
    poller = select.poll()
    for descriptor in descriptors:
        poller.register(descriptor, select.POLLIN)
    end = time.monotonic() + DEADLINE
    remaining = set(descriptors)
    while remaining:
        assert time.monotonic() < end, "cleanup deadline"
        for descriptor, _event in poller.poll(
            int(max(0, end - time.monotonic()) * 1000)
        ):
            remaining.remove(descriptor)
            poller.unregister(descriptor)


def main(description, suite, socket_activation):
    artifacts = json.loads(description.read_text())
    root = Path(tempfile.mkdtemp(prefix="vm-cli.", dir="/tmp"))
    daemon, connection, guest = None, None, None
    unit = None
    concurrent = []
    success = False
    environment = os.environ.copy()
    try:
        for variable, child in (
            ("XDG_RUNTIME_DIR", "run"),
            ("XDG_CONFIG_HOME", "cfg"),
            ("XDG_CACHE_HOME", "cache"),
            ("XDG_DATA_HOME", "data"),
        ):
            (root / child).mkdir(mode=0o700)
            environment[variable] = str(root / child)
        configuration = root / "cfg/libvirt"
        configuration.mkdir()
        (configuration / "qemu.conf").write_text(
            'stdio_handler = "file"\nsecurity_driver = "none"\n'
        )
        control = (
            root / "run/libvirt"
            if socket_activation or suite == "service"
            else root / "control"
        )
        control.mkdir(mode=0o700)
        daemon_config = root / "daemon.conf"
        daemon_config.write_text(
            f'unix_sock_dir = "{control}"\nlog_outputs = "1:file:{root}/daemon.log"\n'
        )
        environment.update(
            DBUS_SESSION_BUS_ADDRESS="unix:path=" + str(root / "no-session-bus"),
            DBUS_SYSTEM_BUS_ADDRESS="unix:path=" + str(root / "no-system-bus"),
        )
        state_directory = root / "run/libvirt/qemu/run"
        if socket_activation or suite == "service":
            runtime = root / "unit"
            runtime.mkdir(mode=0o700)
            environment["RUNTIME_DIRECTORY"] = str(runtime)
            state_directory = runtime / "run/libvirt/qemu/run"
            daemon_command = [
                artifacts["systemd"] + "/bin/systemd-socket-activate",
                "--now",
                "--listen=" + str(control / "virtqemud-sock"),
                "--fdname=virtqemud.socket",
                "--setenv=XDG_RUNTIME_DIR",
                "--setenv=RUNTIME_DIRECTORY",
                artifacts["serviceStart"],
            ]
        else:
            daemon_command = [
                artifacts["libvirt"] + "/bin/virtqemud",
                "-f",
                str(daemon_config),
                "-p",
                str(root / "daemon.pid"),
            ]
        if suite == "service":
            unit = "vm-run-proof-" + uuid.uuid4().hex + ".service"
            run(
                "systemd-run",
                "--user",
                "--collect",
                "--unit=" + unit,
                "--property=Type=notify",
                "--property=KillMode=control-group",
                "--property=Restart=on-failure",
                "--property=TimeoutStopSec=" + str(DEADLINE),
                "--setenv=XDG_RUNTIME_DIR=" + environment["XDG_RUNTIME_DIR"],
                "--setenv=RUNTIME_DIRECTORY=" + environment["RUNTIME_DIRECTORY"],
                artifacts["serviceStart"],
                env=os.environ.copy(),
            )
        else:
            daemon = subprocess.Popen(daemon_command, env=environment)
        socket = control / "virtqemud-sock"
        end = time.monotonic() + DEADLINE
        while not socket.exists():
            assert (
                daemon is None or daemon.poll() is None
            ) and time.monotonic() < end, "daemon startup"
            time.sleep(0.05)
        connection = libvirt.open("qemu+unix:///session?socket=" + str(socket))
        if socket_activation:
            run(
                artifacts["libvirt"] + "/bin/virsh",
                "--connect",
                "qemu:///session",
                "list",
                env=environment,
                capture_output=True,
            )
        config = json.loads(Path(artifacts["configuration"]).read_text())
        config["manager"] = {
            "directory": str(control),
            "socketUnit": "vm-run-nonexistent-test.socket",
        }
        private_config = root / "config.json"
        private_config.write_text(json.dumps(config))
        package = root / "package"
        (package / "bin").mkdir(parents=True)
        launcher = package / "bin/vm-run"
        command = [
            artifacts["python"] + "/bin/python3",
            artifacts["source"] + "/_cli.py",
            str(private_config),
        ]
        launcher.write_text("#!/bin/sh\nexec " + shlex.join(command) + ' "$@"\n')
        launcher.chmod(0o700)
        if suite == "service":
            guest = subprocess.Popen(
                [
                    str(launcher),
                    "offline",
                    "--mem",
                    "3G",
                    "--",
                    "bash",
                    "-euc",
                    "printf 'ready\\n'; read -r finish",
                ],
                env=environment,
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                text=True,
            )
            assert select.select([guest.stdout], [], [], DEADLINE)[0]
            assert guest.stdout.readline().strip() == "ready"
            (directory,) = (root / "cache/vm-run").iterdir()
            daemon_pid = int((root / "unit/daemon.pid").read_text())
            group = Path(f"/proc/{daemon_pid}/cgroup").read_text()
            pids = [daemon_pid]
            for process in Path("/proc").iterdir():
                if not process.name.isdecimal():
                    continue
                try:
                    executable = (process / "exe").resolve().name
                    if str(directory).encode() in (
                        process / "cmdline"
                    ).read_bytes() and any(
                        name in executable for name in ("qemu-system", "virtiofsd")
                    ):
                        assert (process / "cgroup").read_text() == group
                        pids.append(int(process.name))
                except (FileNotFoundError, PermissionError, ProcessLookupError):
                    pass
            assert len(pids) >= 3, "manager, QEMU and helper not sampled"
            descriptors = [os.pidfd_open(pid) for pid in pids]
            run(
                "systemctl",
                "--user",
                "kill",
                "--kill-whom=main",
                "--signal=SIGKILL",
                unit,
            )
            wait_exit(descriptors)
            for descriptor in descriptors:
                os.close(descriptor)
            assert guest.wait(timeout=DEADLINE) != 0
            guest = None
            run("systemctl", "--user", "restart", unit)
            connection.close()
            connection = libvirt.open("qemu+unix:///session?socket=" + str(socket))
            assert not connection.listAllDomains()
            run(launcher, "stop", directory.name, env=environment)
            assert not directory.exists()
            print(
                "Service crash: manager SIGKILL reaps QEMU/helpers; restarted manager permits workspace recovery",
                flush=True,
            )
            success = True
            return
        if suite == "startup":
            probe = root / "blocking-setup"
            probe.write_text(
                "#!"
                + artifacts["python"]
                + "/bin/python3\n"
                + """import json, os
from pathlib import Path
import subprocess, sys
directory = Path(sys.argv[1]).parent if len(sys.argv) > 1 else Path.cwd()
child = subprocess.Popen(["sleep", "infinity"])
(directory / "setup.json").write_text(json.dumps([os.getpid(), child.pid]))
print("setup-ready", flush=True)
child.wait()
"""
            )
            probe.chmod(0o700)
            for phase in ("seeds", "disks"):
                template = config["templates"]["offline"]
                original = template["seeds"], template["createVolumes"]
                if phase == "seeds":
                    template["seeds"] = [str(probe)]
                else:
                    template["createVolumes"] = str(probe)
                private_config.write_text(json.dumps(config))
                for cancellation in ("term", "kill", "stop"):
                    guest = subprocess.Popen(
                        [str(launcher), "offline", "--mem", "3G"],
                        env=environment,
                        stdout=subprocess.PIPE,
                        stderr=subprocess.STDOUT,
                        text=True,
                    )
                    assert select.select([guest.stdout], [], [], DEADLINE)[0], (
                        "setup readiness"
                    )
                    assert guest.stdout.readline().strip() == "setup-ready"
                    (directory,) = (root / "cache/vm-run").iterdir()
                    instance = directory.name
                    pids = json.loads((directory / "setup.json").read_text())
                    pids.append(
                        int(
                            next(
                                line.split()[1]
                                for line in Path(f"/proc/{pids[0]}/status")
                                .read_text()
                                .splitlines()
                                if line.startswith("PPid:")
                            )
                        )
                    )
                    descriptors = [os.pidfd_open(pid) for pid in pids]
                    assert (
                        instance
                        in run(
                            launcher, "ls", env=environment, capture_output=True
                        ).stdout
                    )
                    assert not connection.listAllDomains(), (
                        "setup launched a VM prematurely"
                    )
                    if cancellation == "stop":
                        run(launcher, "stop", instance, env=environment)
                    else:
                        os.kill(
                            guest.pid,
                            signal.SIGTERM
                            if cancellation == "term"
                            else signal.SIGKILL,
                        )
                    assert guest.wait(timeout=DEADLINE) != 0
                    guest = None
                    wait_exit(descriptors)
                    for descriptor in descriptors:
                        os.close(descriptor)
                    if cancellation == "kill":
                        assert directory.exists(), "hard-crash recovery context missing"
                        run(launcher, "stop", instance, env=environment)
                    assert not directory.exists() and not connection.listAllDomains()
                    print(
                        f"Startup {phase}/{cancellation}: command group reaped, workspace recovered, no VM",
                        flush=True,
                    )
                template["seeds"], template["createVolumes"] = original
            success = True
            return
        if suite in ("isolation", "workflows"):
            packages = {}
            for name, fixture in artifacts["fixtures"].items():
                package_path = root / (name + "-package")
                (package_path / "bin").mkdir(parents=True)
                fixture_config = json.loads(Path(fixture["configuration"]).read_text())
                fixture_config["manager"] = config["manager"]
                filename = root / (name + ".json")
                filename.write_text(json.dumps(fixture_config))
                words = [
                    fixture["python"] + "/bin/python3",
                    fixture["source"] + "/_cli.py",
                    str(filename),
                ]
                executable = package_path / "bin/vm-run"
                executable.write_text(
                    "#!/bin/sh\nexec " + shlex.join(words) + ' "$@"\n'
                )
                executable.chmod(0o700)
                packages[name] = package_path
            prefix = [
                "unshare",
                "--user",
                "--map-root-user",
                "--net",
                "--mount",
                "--propagation",
                "private",
                sys.executable,
                "-u",
            ]
            if suite == "isolation":
                words = [
                    str(Path(__file__).with_name("check-vm-run-isolation.py")),
                    "lab",
                    "--host-net",
                    os.readlink("/proc/self/ns/net"),
                    "--scratch-root",
                    "/tmp",
                    "--launcher",
                    str(packages["isolation"] / "bin/vm-run"),
                ]
            else:
                words = [
                    str(Path(__file__).with_name("check-vm-run-workflows.py")),
                    str(packages["agent"]),
                    str(packages["forge"]),
                ]
            subprocess.run(
                [*prefix, *words],
                env=environment | {"VM_RUN_CHECK_STORE_PATH": artifacts["package"]},
                check=True,
                timeout=600,
            )
            assert not connection.listAllDomains(), "suite left a domain"
            success = True
            return
        source = root / "source"
        source.mkdir()
        (source / "input").write_text("original\n")
        extra = root / "extra"
        extra.mkdir()
        (extra / "sentinel").write_text("protected\n")
        health = """set -eu
systemctl is-system-running --quiet
test "$(nproc)" = 2
test "$(ls /sys/class/net)" = lo
test "$(cat /work/source/input)" = original
if printf changed >> /work/source/input; then exit 1; fi
if touch /work/source/created; then exit 1; fi
printf '%s\\n' "$(cat /etc/machine-id)"
awk -F ': ' '/^model name/ { print $2; exit }' /proc/cpuinfo
lsmem --bytes --json --output SIZE
"""
        identities = []
        for _iteration in range(2):
            report = run(
                launcher,
                "offline",
                "--cpus",
                "2",
                "--mem",
                "3G",
                "-p",
                str(source) + ":ro",
                "--",
                "bash",
                "-euc",
                health,
                env=environment,
                capture_output=True,
            )
            identities.append(report.stdout)
            lines = report.stdout.splitlines()
            assert (
                sum(
                    int(block["size"])
                    for block in json.loads("\n".join(lines[2:]))["memory"]
                )
                == 3 * 1024**3
            )
            assert not list((root / "cache/vm-run").iterdir()), (
                "normal exit left an instance"
            )
        assert identities[0] == identities[1], "guest identity changed"
        host_model = next(
            line.split(":", 1)[1].strip()
            for line in Path("/proc/cpuinfo").read_text().splitlines()
            if line.startswith("model name")
        )
        assert host_model not in identities[0], "host CPU model exposed"
        assert (source / "input").read_text() == "original\n" and not (
            source / "created"
        ).exists()
        for size in ("2G", "2048M"):
            rejected = subprocess.run(
                [str(launcher), "offline", "--mem", size],
                check=False,
                env=environment,
                text=True,
                capture_output=True,
                timeout=DEADLINE,
            )
            assert rejected.returncode and "exactly 2 GiB" in rejected.stderr
        guest = subprocess.Popen(
            [
                str(launcher),
                "offline",
                "--mem",
                "3G",
                "-p",
                str(source),
                "--",
                "bash",
                "-euc",
                "printf 'ready\\n'; read -r finish",
            ],
            env=environment,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            text=True,
        )
        assert select.select([guest.stdout], [], [], DEADLINE)[0]
        assert guest.stdout.readline().strip() == "ready", (
            "interactive guest exited before readiness"
        )
        instances = list((root / "cache/vm-run").iterdir())
        assert len(instances) == 1
        instance = instances[0].name
        assert (
            instance in run(launcher, "ls", env=environment, capture_output=True).stdout
        )
        run(
            launcher,
            "attach",
            instance,
            "--",
            "bash",
            "-euc",
            "printf owned > /work/source/owned",
            env=environment,
        )
        assert (source / "owned").stat().st_uid == os.getuid()
        # Both production QEMU and libvirt reject ACLs on announced submounts;
        # the export root tests actual ACL support independently of that gap.
        try:
            run(
                launcher,
                "attach",
                instance,
                "--",
                "bash",
                "-euc",
                "printf test > /work/acl-test; setfacl -m u:1000:r-- /work/acl-test",
                env=environment,
            )
            acl = run(
                "getfacl",
                "--numeric",
                "--omit-header",
                instances[0] / "work/acl-test",
                capture_output=True,
            ).stdout
            assert f"user:{os.getuid()}:r--" in acl, (
                "guest POSIX ACL did not reach the caller-owned file"
            )
        finally:
            run(
                launcher,
                "attach",
                instance,
                "--",
                "rm",
                "-f",
                "/work/acl-test",
                env=environment,
            )
        run(launcher, "mount", "--ro", instance, extra, "readonly", env=environment)
        run(
            launcher,
            "attach",
            instance,
            "--",
            "bash",
            "-euc",
            'test "$(cat /work/readonly/sentinel)" = protected; '
            "if printf changed >> /work/readonly/sentinel; then exit 1; fi; "
            "if touch /work/readonly/new; then exit 1; fi",
            env=environment,
        )
        run(launcher, "umount", instance, "readonly", env=environment)
        run(launcher, "stop", instance, env=environment)
        guest.wait(timeout=DEADLINE)
        guest = None
        assert not list((root / "cache/vm-run").iterdir())
        print(
            "Integrated CLI: two offline boots, identity/CPU/resources, initial/live read-only, caller writes, attach/mount/umount/stop and normal cleanup passed",
            flush=True,
        )
        for cpus in (1, 2):
            child = subprocess.Popen(
                [
                    str(launcher),
                    "offline",
                    "--mem",
                    "3G",
                    "--cpus",
                    str(cpus),
                    "--",
                    "bash",
                    "-euc",
                    "printf 'ready\\n'; read -r finish",
                ],
                env=environment,
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                text=True,
            )
            concurrent.append(child)
            assert select.select([child.stdout], [], [], DEADLINE)[0]
            assert child.stdout.readline().strip() == "ready"
        live = [
            json.loads(filename.read_text())
            for filename in (root / "cache/vm-run").glob("*/instance.json")
        ]
        live.sort(key=lambda instance: instance["cpus"])
        assert len(live) == len(connection.listAllDomains()) == 2
        for kind in ("user", "net", "mount"):
            assert (
                len(
                    {
                        next(
                            n["identity"]
                            for n in item["namespaces"]
                            if n["kind"] == kind
                        )
                        for item in live
                    }
                )
                == 2
            )
        for item in live:
            domain = connection.lookupByUUIDString(item["uuid"])
            assert (
                ET.fromstring(domain.XMLDesc()).find("hwuuid").text
                == config["templates"]["offline"]["machineId"]
            )
            assert run(
                launcher,
                "attach",
                item["id"],
                "--",
                "nproc",
                env=environment,
                capture_output=True,
            ).stdout.strip() == str(item["cpus"])
        connection.lookupByUUIDString(live[0]["uuid"]).destroy()
        concurrent[0].wait(timeout=DEADLINE)
        assert connection.lookupByUUIDString(live[1]["uuid"]).isActive()
        run(
            launcher,
            "attach",
            live[1]["id"],
            "--",
            "systemctl",
            "is-system-running",
            "--quiet",
            env=environment,
        )
        concurrent[1].stdin.write("finish\n")
        concurrent[1].stdin.flush()
        assert concurrent[1].wait(timeout=DEADLINE) == 0
        assert not connection.listAllDomains()
        assert not list((root / "cache/vm-run").iterdir())
        concurrent.clear()
        print(
            "Shared actual CLI: two isolated domains/resources, stable hardware UUID, successful external destroy and second-VM survival passed",
            flush=True,
        )
        # The same real CLI dies without running Python finally or shell traps.
        (work_share,) = config["templates"]["offline"]["shares"]
        work_share["cache"] = "never"
        # Test input: prove an arbitrary concrete helper option survives XML.
        work_share["extraArgs"] = ["--thread-pool-size=3"]
        private_config.write_text(json.dumps(config))
        guest = subprocess.Popen(
            [
                str(launcher),
                "offline",
                "--mem",
                "3G",
                "--",
                "bash",
                "-euc",
                "printf 'ready\\n'; read -r finish",
            ],
            env=environment,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            text=True,
        )
        assert select.select([guest.stdout], [], [], DEADLINE)[0]
        assert guest.stdout.readline().strip() == "ready"
        (instance_dir,) = (root / "cache/vm-run").iterdir()
        instance = json.loads((instance_dir / "instance.json").read_text())
        pids = []
        transport_pid, holder_pid = None, None
        qemu_pid = int((state_directory / (instance["id"] + ".pid")).read_text())
        for process in Path("/proc").iterdir():
            if not process.name.isdecimal():
                continue
            try:
                command_line = (process / "cmdline").read_bytes()
                # Pasta's nondumpable sandbox can deny its exe link; identify
                # its scoped argv before inspecting other executables.
                if (
                    Path(os.fsdecode(command_line.split(b"\0")[0])).name.startswith(
                        "pasta"
                    )
                    and str(instance_dir).encode() in command_line
                ):
                    pids.append(int(process.name))
                    transport_pid = int(process.name)
                    continue
                executable = (process / "exe").resolve().name
                if str(instance_dir).encode() in command_line and any(
                    name in executable
                    for name in (
                        "qemu-system",
                        "virtiofsd",
                        "passt",
                        "pasta",
                        "python",
                        "bash",
                    )
                ):
                    pids.append(int(process.name))
                    if command_line.startswith(
                        ("vm-run-holder:" + str(instance_dir)).encode()
                    ):
                        holder_pid = int(process.name)
                    if "virtiofsd" in executable:
                        arguments = command_line.decode().split("\0")
                        assert "--posix-acl" in arguments and "--xattr" in arguments
                        assert "--thread-pool-size=3" in arguments
                        assert arguments[arguments.index("--cache") + 1] == "never"
            except (FileNotFoundError, PermissionError, ProcessLookupError):
                pass
        pids = sorted(set(pids))
        assert qemu_pid in pids and len(pids) >= 4, (
            "VM, helper, pasta and holder not all sampled"
        )
        assert transport_pid in pids and holder_pid in pids, (
            "transport/holder not explicitly sampled"
        )
        descriptors = [os.pidfd_open(pid) for pid in pids]
        # Direct and /proc aliases must not expose the manager to the VMM context.
        creator_pid = guest.pid
        check = (
            "import socket,sys; s=socket.socket(socket.AF_UNIX); "
            "\ntry: s.connect(sys.argv[1])\nexcept (FileNotFoundError,PermissionError): pass\n"
            "else: raise AssertionError('manager reachable')"
        )
        for path in (
            socket,
            Path(f"/proc/{daemon.pid}/root") / str(socket).lstrip("/"),
            Path(f"/proc/{creator_pid}/root") / str(socket).lstrip("/"),
        ):
            run(
                "nsenter",
                "-t",
                qemu_pid,
                "-U",
                "-m",
                "-n",
                "--preserve-credentials",
                "--",
                sys.executable,
                "-c",
                check,
                path,
            )
        os.kill(guest.pid, signal.SIGKILL)
        guest.wait(timeout=DEADLINE)
        guest = None
        wait_exit(descriptors)
        for descriptor in descriptors:
            os.close(descriptor)
        assert not connection.listAllDomains(), "creator death left a libvirt domain"
        run(launcher, "stop", instance["id"], env=environment)
        assert not instance_dir.exists(), "stale workspace cleanup failed"
        print(
            "Creator SIGKILL: autodestroy reaps VM/helpers, lease EOF reaps pasta/holder, management socket and /proc aliases denied; stale workspace stop cleans up",
            flush=True,
        )
        for failed_owner in ("holder", "pasta"):
            guest = subprocess.Popen(
                [
                    str(launcher),
                    "offline",
                    "--mem",
                    "3G",
                    "--",
                    "bash",
                    "-euc",
                    "printf 'ready\\n'; read -r finish",
                ],
                env=environment,
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )
            assert select.select([guest.stdout], [], [], DEADLINE)[0]
            assert guest.stdout.readline().strip() == "ready"
            (instance_dir,) = (root / "cache/vm-run").iterdir()
            match = []
            for process in Path("/proc").iterdir():
                if not process.name.isdecimal():
                    continue
                try:
                    command = (process / "cmdline").read_bytes()
                    if (
                        failed_owner == "holder"
                        and command.startswith(
                            ("vm-run-holder:" + str(instance_dir)).encode()
                        )
                    ) or (
                        failed_owner == "pasta"
                        and str(instance_dir).encode() in command
                        and Path(os.fsdecode(command.split(b"\0")[0])).name.startswith(
                            "pasta"
                        )
                    ):
                        match.append(int(process.name))
                except (FileNotFoundError, PermissionError, ProcessLookupError):
                    pass
            assert len(match) == 1, (
                f"expected one {failed_owner} target, found {len(match)}"
            )
            (pid,) = match
            os.kill(pid, signal.SIGKILL)
            assert guest.wait(timeout=DEADLINE) != 0
            assert "namespace holder or pasta exited" in guest.stderr.read()
            guest = None
            assert not instance_dir.exists() and not connection.listAllDomains()
            print(f"{failed_owner} SIGKILL cleans the VM and workspace", flush=True)
        print(
            "Owner failure: holder and pasta SIGKILL both stop the session/domain and clean the workspace",
            flush=True,
        )
        success = True
    finally:
        for child in concurrent:
            if child.poll() is None:
                child.terminate()
            child.wait(timeout=DEADLINE)
        if guest is not None:
            guest.terminate()
            guest.wait(timeout=DEADLINE)
        if connection is not None:
            try:
                for domain in connection.listAllDomains():
                    domain.destroy()
            except libvirt.libvirtError:
                if unit is None:
                    raise
            finally:
                connection.close()
        if unit is not None:
            run("systemctl", "--user", "stop", unit)
        if daemon is not None:
            daemon.terminate()
            daemon.wait(timeout=DEADLINE)
        if success:
            shutil.rmtree(root)
        else:
            print("Private diagnostics retained at " + str(root), file=sys.stderr)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("description", type=Path)
    parser.add_argument(
        "--suite",
        choices=("core", "startup", "service", "isolation", "workflows"),
        default="core",
    )
    parser.add_argument("--socket-activation", action="store_true")
    args = parser.parse_args()
    main(args.description, args.suite, args.socket_activation)
