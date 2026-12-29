#!/usr/bin/env python3
"""Exercise QEMU workflows inside an initially empty rootless network namespace."""
import json
import os
from pathlib import Path
import select
import subprocess
import sys
import tempfile


def run(*args, **kwargs):
    return subprocess.run(args, text=True, check=True, timeout=60, **kwargs)


assert os.getuid() == 0, "Run under unshare --user --map-root-user --net --mount"
assert [link["ifname"] for link in json.loads(run("ip", "-j", "link", capture_output=True).stdout)] == ["lo"]
agent, forge = sys.argv[1:]
# No physical interface or connection to the host network. Pasta sees a
# synthetic uplink; Guest addressing and boot need no external service.
run("ip", "link", "set", "lo", "up")
run("ip", "link", "add", "uplink", "type", "veth", "peer", "name", "peer0")
for interface, ipv4, ipv6 in [("uplink", "11.0.0.10/24", "2600::10/64")]:
    run("ip", "address", "add", ipv4, "dev", interface)
    run("ip", "-6", "address", "add", ipv6, "dev", interface, "nodad")
    run("ip", "link", "set", interface, "up")
run("ip", "link", "set", "peer0", "up")
run("ip", "route", "add", "default", "via", "11.0.0.1")
run("ip", "-6", "route", "add", "default", "via", "2600::1")

check = r'''
set -euo pipefail
trap 'echo "Workflow failed at line $LINENO: $BASH_COMMAND" >&2' ERR
systemctl is-system-running --quiet
test "$(nproc)" = 2
test "$(lsmem --bytes --json --output SIZE | jq '[.memory[].size | tonumber] | add')" = 3221225472
mountpoint -q "$HOME/.codex"
marker="$HOME/.codex/vm-run-workflow-test"
if [[ $1 == empty ]]; then
  test ! -e "$marker"
else
  read -r writer old_path < "$marker"
  test "$writer" = "$1"
  test ! -e "$old_path"
fi
test "$(findmnt -n -o FSTYPE /nix/store | sort -u)" = overlay
if [[ $2 == forge ]]; then
  test -x "$3/bin/vm-run"
  nix-store --query --hash "$3" >/dev/null
  findmnt -n -o OPTIONS /nix/.ro-store | grep -Eq '(^|,)ro(,|$)'
fi
printf '%s\n' "$2" > /tmp/vm-run-overlay-test
path=$(nix-store --add /tmp/vm-run-overlay-test)
test "$(cat "$path")" = "$2"
printf '%s %s\n' "$2" "$path" > "$marker"
nix --version >/dev/null
codex --version >/dev/null
printf 'written\n' > /work/initial/written
printf 'workflow-ready\n'
read -r finish
test "$finish" = finish
'''

with tempfile.TemporaryDirectory(prefix="vm-run-workflows.", dir="/tmp") as scratch:
    scratch = Path(scratch)
    env = os.environ | {"XDG_CACHE_HOME": str(scratch), "XDG_DATA_HOME": str(scratch)}
    initial, extra = scratch / "initial", scratch / "extra"
    initial.mkdir()
    extra.mkdir()
    (extra / "sentinel").write_text("original\n")
    previous = "empty"
    for index, (template, package) in enumerate([( "agent", agent), ("forge", forge), ("agent", agent)]):
        launcher = package + "/bin/vm-run"
        guest = subprocess.Popen([launcher, template, "--cpus", "2", "--mem", "3G", "-p", str(initial),
                                  "--", "bash", "-euc", check, "probe", previous, template,
                                  os.environ.get("VM_RUN_CHECK_STORE_PATH", package)],
                                 env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        try:
            # Fixture policy: bound build-free guest startup and checks.
            assert select.select([guest.stdout], [], [], 120)[0], "Guest readiness deadline"
            assert guest.stdout.readline().strip() == "workflow-ready", "Guest exited before readiness"
            assert (initial / "written").read_text() == "written\n"
            instances = list((scratch / "vm-run").glob(template + "-*"))
            assert len(instances) == 1
            instance = instances[0].name
            assert instance in run(launcher, "ls", env=env, capture_output=True).stdout
            run(launcher, "attach", instance, "--", "test", "-f", "/work/initial/written", env=env)
            busy = subprocess.run([launcher, "umount", instance, "initial"], env=env,
                                  capture_output=True, text=True, timeout=60)
            assert busy.returncode != 0 and "in use" in busy.stderr, "Busy mount was removed"
            run(launcher, "mount", "--ro", instance, str(extra), "readonly", env=env)
            run(launcher, "attach", instance, "--", "bash", "-euc",
                'test "$(cat /work/readonly/sentinel)" = original; '
                'if printf changed >> /work/readonly/sentinel; then exit 1; fi; '
                'if touch /work/readonly/new; then exit 1; fi', env=env)
            assert (extra / "sentinel").read_text() == "original\n" and not (extra / "new").exists()
            run(launcher, "umount", instance, "readonly", env=env)
            if index == 2:
                run(launcher, "stop", instance, env=env)
                guest.wait(timeout=60)
            else:
                guest.stdin.write("finish\n")
                guest.stdin.flush()
                assert guest.wait(timeout=60) == 0
            assert not instances[0].exists(), "Instance directory survived shutdown"
            previous = template
            print(template + ": sizing, CLI, storage, attach, mounts and cleanup passed", flush=True)
        finally:
            if guest.poll() is None:
                for directory in (scratch / "vm-run").glob("*/"):
                    if (directory / "instance.json").exists() or (directory / "pid").exists():
                        subprocess.run([launcher, "stop", directory.name], env=env, timeout=60, check=False)
                guest.wait(timeout=60)
    assert not list((scratch / "vm-run").glob("*/instance.json"))
    assert not list((scratch / "vm-run").glob("*/pid"))
print("Disconnected workflow checks passed")
