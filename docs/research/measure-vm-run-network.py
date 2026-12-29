#!/usr/bin/env python3
"""Measure the vm-run QEMU network path in a disconnected rootless lab.

Claim under test: compare verified local TCP throughput, HTTP latency,
launch-to-artifact time and total VM process-group PSS. No WAN claim.
"""
import argparse
from contextlib import closing
import hashlib
import http.client
import http.server
import json
import os
from pathlib import Path
import select
import signal
import socket
import statistics
import subprocess
import sys
import tempfile
import threading
import time

SMALL = b"fixture\n" * 16
CHUNK = bytes(range(256)) * 256
ARTIFACT_BYTES = 64 * 1024 * 1024  # Representative dependency archive, fixture policy.
DIGEST = hashlib.sha256(CHUNK * (ARTIFACT_BYTES // len(CHUNK))).hexdigest()
ADDRESSES = {"v4": "11.1.0.2", "v6": "2601::2"}


def run(*command, **kwargs):
    return subprocess.run(command, check=True, text=True, timeout=60, **kwargs)


def emit(value):
    print(json.dumps(value), flush=True)


def serve():
    print("namespace-ready", flush=True)
    assert input() == "start"

    class Handler(http.server.BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"
        def setup(self):
            super().setup()
            self.connection.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        def log_message(self, *args):
            pass
        def do_GET(self):
            assert self.path in ["/small", "/artifact"]
            self.send_response(200)
            self.send_header("Content-Length", str(len(SMALL) if self.path == "/small" else ARTIFACT_BYTES))
            self.end_headers()
            if self.path == "/small":
                self.wfile.write(SMALL)
            else:
                for _ in range(ARTIFACT_BYTES // len(CHUNK)):
                    self.wfile.write(CHUNK)

    class Server(http.server.ThreadingHTTPServer):
        address_family = socket.AF_INET6
        daemon_threads = True
        def server_bind(self):
            self.socket.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
            super().server_bind()

    http_server = Server(("::", 18080), Handler)
    threading.Thread(target=http_server.serve_forever, daemon=True).start()
    iperf = subprocess.Popen(["iperf3", "-s", "--forceflush"], stdout=subprocess.PIPE,
                             stderr=subprocess.STDOUT, text=True)
    ready = threading.Event()
    def drain():
        for line in iperf.stdout:
            if "Server listening on" in line:
                ready.set()
    threading.Thread(target=drain, daemon=True).start()
    try:
        assert ready.wait(10), "iperf server readiness deadline"
        emit({"server_ready": True, "iperf_pid": iperf.pid})
        sys.stdin.read()
    finally:
        iperf.terminate()
        iperf.wait(timeout=10)
        http_server.shutdown()


def wait_ipv6():
    monitor = subprocess.Popen(["ip", "-6", "monitor", "address", "route"], stdout=subprocess.PIPE)
    deadline = time.monotonic() + 20  # Fixture cap, matching the isolation suite.
    try:
        while True:
            try:
                with socket.socket(socket.AF_INET6, socket.SOCK_DGRAM) as stream:
                    stream.connect((ADDRESSES["v6"], 5201))
                    assert stream.getsockname()[0] != "::"
                return
            except OSError:
                remaining = deadline - time.monotonic()
                assert remaining > 0 and select.select([monitor.stdout], [], [], remaining)[0], "IPv6 readiness deadline"
                assert os.read(monitor.stdout.fileno(), 65536)
    finally:
        monitor.terminate()
        monitor.wait(timeout=5)


def artifact(address):
    start = time.monotonic()
    with closing(http.client.HTTPConnection(address, 18080, timeout=20)) as client:
        client.request("GET", "/artifact")
        response = client.getresponse()
        assert response.status == 200
        body = response.read()
        assert len(body) == ARTIFACT_BYTES and hashlib.sha256(body).hexdigest() == DIGEST
    return time.monotonic() - start


def guest(args):
    if not args.native:
        assert os.cpu_count() == 2
        memory = json.loads(run("lsmem", "--bytes", "--json", "--output", "SIZE", capture_output=True).stdout)
        assert sum(int(item["size"]) for item in memory["memory"]) == 4 * 1024**3
    wait_ipv6()
    emit({"ready": True})
    assert input() == "go"
    # First real user operation after guest/network readiness, including validation.
    emit({"first_artifact_s": artifact(ADDRESSES["v4"]), "artifact_bytes": ARTIFACT_BYTES})
    for family, address in ADDRESSES.items():
        times = []
        with closing(http.client.HTTPConnection(address, 18080, timeout=10)) as client:
            client.request("GET", "/small")
            assert client.getresponse().read() == SMALL  # Warm the persistent connection.
            for _ in range(100):
                start = time.monotonic_ns()
                client.request("GET", "/small")
                response = client.getresponse()
                assert response.status == 200 and response.read() == SMALL
                times.append((time.monotonic_ns() - start) / 1e6)
        emit({"http": family, "requests": 100, "bytes": 100 * len(SMALL),
              "median_ms": statistics.median(times), "p95_ms": sorted(times)[94],
              "artifact_s": artifact(address), "artifact_bytes": ARTIFACT_BYTES})
        for parallel in args.parallel:
            for direction in ["upload", "download"]:
                label = f"{family}-{direction}-p{parallel}"
                emit({"start_test": label})
                report = json.loads(run("iperf3", "-c", address, "-J", "-t", "3", "-O", "1", "-P", str(parallel),
                                        *( ["-R"] if direction == "download" else []),
                                        capture_output=True).stdout)
                assert "error" not in report, report
                end = report["end"]
                received = end["sum_received"]
                assert received["bytes"] > 0 and received["seconds"] >= 2.5
                assert len(end["streams"]) == parallel
                emit({"iperf": label, "received_bytes": received["bytes"], "seconds": received["seconds"],
                      "mbps": received["bits_per_second"] / 1e6,
                      "retransmits": end["sum_sent"].get("retransmits", 0),
                      "endpoint_cpu": end["cpu_utilization_percent"]})
    emit({"complete": True, "failures": 0})
    assert input() == "finish"


def processes(group):
    rows = []
    for process in Path("/proc").iterdir():
        if not process.name.isdecimal():
            continue
        try:
            if os.getpgid(int(process.name)) != group:
                continue
            exe = (process / "exe").resolve().name
            command = (process / "cmdline").read_bytes()
            if "qemu-system" in exe:
                role = "vmm"
            elif "virtiofsd" in exe:
                role = "virtiofsd"
            elif "--config-net" in command.decode(errors="replace"):
                role = "outer-pasta"
            else:
                role = "other"
            rows.append((process, role))
        except (FileNotFoundError, ProcessLookupError, PermissionError):
            continue
    return rows


def memory(group):
    result = {}
    for process, role in processes(group):
        values = {}
        for line in (process / "smaps_rollup").read_text().splitlines():
            words = line.split()
            if words[0] in ["Pss:", "Rss:"]:
                values[words[0][:-1].lower() + "_kib"] = int(words[1])
        row = result.setdefault(role, {"pss_kib": 0, "rss_kib": 0, "count": 0})
        for field, value in values.items():
            row[field] += value
        row["count"] += 1
    assert result.get("vmm", {}).get("count") == 1 and "outer-pasta" in result, result
    return result


def cpu_snapshot(group, peer, iperf):
    rows = processes(group) + [(Path(f"/proc/{peer}"), "http-server"), (Path(f"/proc/{iperf}"), "iperf-server")]
    result = {}
    for process, role in rows:
        try:
            # Process totals include short-lived iperf worker threads.
            words = (process / "stat").read_text().rsplit(")", 1)[1].split()
            result[str(process)] = (role, int(words[11]) + int(words[12]))
            for task in (process / "task").iterdir():
                words = (task / "stat").read_text().rsplit(")", 1)[1].split()
                result[str(task)] = (role, int(words[11]) + int(words[12]))
        except (FileNotFoundError, ProcessLookupError):
            continue
    return time.monotonic(), result


def cpu_delta(before, after):
    elapsed = after[0] - before[0]
    hz = os.sysconf("SC_CLK_TCK")
    result = {}
    for task, (role, ticks) in after[1].items():
        if task not in before[1]:
            continue
        percent = 100 * (ticks - before[1][task][1]) / hz / elapsed
        row = result.setdefault(role, {"cpu_percent": 0, "busiest_thread_percent": 0})
        if "/task/" in task:
            row["busiest_thread_percent"] = max(row["busiest_thread_percent"], percent)
        else:
            row["cpu_percent"] += percent
    return result


def read_report(process, timeout=90):
    assert select.select([process.stdout], [], [], timeout)[0], "Guest output deadline"
    line = process.stdout.readline()
    assert line, f"Guest exited early: {process.poll()}"
    return json.loads(line)


def lab(args):
    assert os.getuid() == 0 and os.readlink("/proc/self/ns/net") != args.host_net
    assert [item["ifname"] for item in json.loads(run("ip", "-j", "link", capture_output=True).stdout)] == ["lo"]
    script = str(Path(__file__).resolve())
    peer = subprocess.Popen(["unshare", "--net", sys.executable, "-u", script, "serve"],
                            stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    assert peer.stdout.readline().strip() == "namespace-ready"
    outputs = []
    with tempfile.TemporaryDirectory(prefix="vm-run-perf.", dir="/tmp") as scratch_dir:
        scratch = Path(scratch_dir)
        try:
            run("ip", "link", "set", "lo", "up")
            run("ip", "link", "add", "uplink", "type", "veth", "peer", "name", "peer0")
            run("ip", "link", "set", "peer0", "netns", str(peer.pid))
            peer_cmd = ["nsenter", "-t", str(peer.pid), "-n", "--"]
            for prefix, interface, ipv4, ipv6 in [([], "uplink", "11.0.0.10/24", "2600::10/64"),
                                                 (peer_cmd, "peer0", "11.0.0.1/24", "2600::1/64")]:
                run(*prefix, "ip", "link", "set", "lo", "up")
                run(*prefix, "ip", "link", "set", interface, "up")
                run(*prefix, "ip", "address", "add", ipv4, "dev", interface)
                run(*prefix, "ip", "-6", "address", "add", ipv6, "dev", interface, "nodad")
            run("ip", "route", "add", "default", "via", "11.0.0.1")
            run("ip", "-6", "route", "add", "default", "via", "2600::1")
            for address in ["11.1.0.2/32", "2601::2/128"]:
                run(*peer_cmd, "ip", "address", "add", address, "dev", "peer0", *(["nodad"] if ":" in address else []))
            peer.stdin.write("start\n")
            peer.stdin.flush()
            server = json.loads(peer.stdout.readline())
            assert server["server_ready"]
            fixture = scratch / "fixtures"
            fixture.mkdir()
            (fixture / "measure.py").write_text(Path(script).read_text())
            env = os.environ | {"XDG_CACHE_HOME": str(scratch), "XDG_DATA_HOME": str(scratch)}
            for repetition in range(args.repetitions):
                order = ["native" if args.baseline else "qemu"]
                for name in order:
                    command = ([sys.executable, "-u", script, "guest", "--native"] if name == "native" else
                               [args.qemu, name, "--cpus", "2", "--mem", "4G", "-p", f"{fixture}:ro", "--",
                                "python3", "-u", "/work/fixtures/measure.py", "guest"])
                    command += ["--parallel", *map(str, args.parallel)]
                    started = time.monotonic()
                    vm = subprocess.Popen(command, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                          bufsize=0)
                    row = {"backend": name, "repetition": repetition + 1, "reports": []}
                    try:
                        assert read_report(vm).get("ready")
                        row["ready_s"] = time.monotonic() - started
                        group = None
                        if name != "native":
                            dirs = list((scratch / "vm-run").glob(name + "-*"))
                            assert len(dirs) == 1
                            group = int((dirs[0] / "pid").read_text())
                            row["idle_memory"] = memory(group)
                        vm.stdin.write(b"go\n")
                        vm.stdin.flush()
                        before = None
                        while True:
                            report = read_report(vm)
                            if "first_artifact_s" in report:
                                row["launch_to_artifact_s"] = time.monotonic() - started
                            if args.profile and group:
                                snap = cpu_snapshot(group, peer.pid, server["iperf_pid"])
                                if "start_test" in report:
                                    before = snap
                                elif "iperf" in report:
                                    report["host_cpu"] = cpu_delta(before, snap)
                            row["reports"].append(report)
                            if "iperf" in report:
                                print(f"{name} run {repetition + 1}: {report['iperf']} verified", file=sys.stderr, flush=True)
                            if report.get("complete"):
                                assert report["failures"] == 0
                                break
                        if group:
                            row["loaded_memory"] = memory(group)
                        vm.stdin.write(b"finish\n")
                        vm.stdin.flush()
                        assert vm.wait(timeout=30) == 0
                        if name != "native":
                            assert not dirs[0].exists()
                        outputs.append(row)
                        emit(row)
                        Path(args.output).write_text(json.dumps(outputs, indent=2) + "\n")
                    finally:
                        if vm.poll() is None:
                            for pidfile in scratch.glob("vm-run/*/pid"):
                                try:
                                    os.killpg(int(pidfile.read_text()), signal.SIGTERM)
                                except ProcessLookupError:
                                    pass
                            vm.terminate()
                            vm.wait(timeout=30)
        finally:
            peer.stdin.close()
            peer.wait(timeout=30)
    emit({"measurement_complete": True, "samples": len(outputs), "failures": 0})


def summarize(path):
    rows = json.loads(Path(path).read_text())
    assert len(rows) == 5, "Need five completed QEMU samples"
    result = {}
    def spread(values):
        return {"median": statistics.median(values), "min": min(values), "max": max(values)}
    for backend in ["qemu"]:
        group = [row for row in rows if row["backend"] == backend]
        assert sorted(row["repetition"] for row in group) == list(range(1, 6))
        for row in group:
            assert row["reports"][-1] == {"complete": True, "failures": 0}
            assert len([r for r in row["reports"] if "iperf" in r]) == 4
            assert len([r for r in row["reports"] if "http" in r]) == 2
        metrics = {key: spread([row[key] for row in group])
                   for key in ["ready_s", "launch_to_artifact_s"]}
        for state in ["idle_memory", "loaded_memory"]:
            metrics[state + "_pss_mib"] = spread([sum(r["pss_kib"] for r in row[state].values()) / 1024
                                                 for row in group])
            for role in group[0][state]:
                metrics[state + "_" + role + "_pss_mib"] = spread([row[state][role]["pss_kib"] / 1024
                                                                     for row in group])
        for family in ["v4", "v6"]:
            http = [next(r for r in row["reports"] if r.get("http") == family) for row in group]
            assert all(r["requests"] == 100 and r["artifact_bytes"] == ARTIFACT_BYTES for r in http)
            for key in ["median_ms", "p95_ms", "artifact_s"]:
                metrics[family + "_http_" + key] = spread([r[key] for r in http])
            for direction in ["upload", "download"]:
                label = family + "-" + direction + "-p2"
                tests = [next(r for r in row["reports"] if r.get("iperf") == label) for row in group]
                assert all(r["received_bytes"] > 0 and r["seconds"] >= 2.5 for r in tests)
                metrics[label + "_gbps"] = spread([r["mbps"] / 1000 for r in tests])
                metrics[label + "_retransmits"] = [r["retransmits"] for r in tests]
        result[backend] = metrics
    emit({"summary": result, "samples": len(rows), "tcp_tests": 20, "http_requests": 1000,
          "verified_artifacts": 15, "failures": 0})


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["lab", "serve", "guest", "summary"])
    parser.add_argument("--host-net")
    parser.add_argument("--qemu")
    parser.add_argument("--output")
    parser.add_argument("--repetitions", type=int, default=5)
    parser.add_argument("--parallel", type=int, nargs="+", default=[2])
    parser.add_argument("--native", action="store_true")
    parser.add_argument("--baseline", action="store_true")
    parser.add_argument("--profile", action="store_true")
    args = parser.parse_args()
    if args.mode == "serve":
        serve()
    elif args.mode == "guest":
        guest(args)
    elif args.mode == "summary":
        summarize(args.output)
    else:
        lab(args)
