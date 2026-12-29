#!/usr/bin/env python3
"""Check the bind helper through a less privileged receiving mount namespace."""
import errno
import os
from pathlib import Path
import select
import shutil
import subprocess
import sys
import tempfile


def run(*args, **kwargs):
    # Per-operation fixture deadline, matching the VM workflow fixture.
    return subprocess.run([str(arg) for arg in args], check=True, timeout=60, **kwargs)


def receive(process):
    assert select.select([process.stdout], [], [], 60)[0], "receiver deadline"
    return process.stdout.readline().strip()


def readonly(path):
    try:
        with path.open("a") as stream:
            stream.write("changed")
    except OSError as error:
        assert error.errno == errno.EROFS, error
    else:
        raise AssertionError("received mount was writable")


def receiver(root):
    work = root / "work"
    print("ready", flush=True)
    assert input() == "mounted"
    assert (work / "ro/sentinel").read_text() == "original"
    readonly(work / "ro/sentinel")
    denied = subprocess.run(["mount", "-o", "remount,bind,rw", str(work / "ro")],
                            capture_output=True, timeout=60)
    assert denied.returncode != 0, "receiver cleared locked read-only flag"
    readonly(work / "ro/sentinel")
    (work / "rw/owned").write_text("owned")
    run("mount", "--bind", root / "source", work / "child")
    print("checked", flush=True)
    assert input() == "unmounted"
    assert not (work / "ro/sentinel").exists()
    assert not (work / "rw/sentinel").exists()


def main(helper):
    assert os.getuid() == 0, "run inside an unprivileged user namespace"
    assert os.readlink("/proc/self/ns/mnt") != os.environ["VM_RUN_HOST_MOUNT"]
    for api in ("auto", "always"):
        root = Path(tempfile.mkdtemp(prefix="vm-mounts.", dir="/tmp"))
        work = root / "work"
        work.mkdir()
        (root / "source").mkdir()
        (root / "source/sentinel").write_text("original")
        for name in ("ro", "rw", "child"):
            (work / name).mkdir()
        run("mount", "--bind", work, work)
        run("mount", "--make-shared", work)
        child = subprocess.Popen(["unshare", "--user", "--map-root-user", "--mount",
                                  "--propagation", "slave", sys.executable, "-u", __file__,
                                  "receiver", str(root)], text=True,
                                 stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        try:
            assert receive(child) == "ready"
            env = os.environ | {"LIBMOUNT_FORCE_MOUNT2": api}
            run(helper, "ro", root / "source", work / "ro", env=env)
            run(helper, "rw", root / "source", work / "rw", env=env)
            child.stdin.write("mounted\n")
            child.stdin.flush()
            assert receive(child) == "checked"
            assert (root / "source/owned").read_text() == "owned"
            assert (root / "source/sentinel").read_text() == "original"
            assert not (work / "child/sentinel").exists(), "receiver propagated back"
            assert not list(root.glob("bind.*")), "staging directory survived"
            run("umount", work / "ro")
            run("umount", work / "rw")
            child.stdin.write("unmounted\n")
            child.stdin.flush()
            assert child.wait(timeout=60) == 0
            print(api + ": propagation, locked read-only, writes, unmount and staging cleanup passed")
        finally:
            if child.poll() is None:
                child.kill()
                child.wait(timeout=60)
            run("umount", "--recursive", work)
            shutil.rmtree(root)


if __name__ == "__main__":
    if sys.argv[1] == "receiver":
        receiver(Path(sys.argv[2]))
    else:
        main(sys.argv[1])
