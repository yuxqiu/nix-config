#!/usr/bin/env python3
"""Run under unshare -Urnm; every address belongs to an isolated fixture.

The outer lab has no physical interface. A veth peer supplies fake internet,
LAN and DNS services. No packet from this test can reach the host network.
Socket timeouts bound tests of intentionally unreachable destinations.
"""

import argparse
import json
import os
from pathlib import Path
import shutil
import signal
import select
import socket
import socketserver
import subprocess
import sys
import tempfile
import threading
import time


def run(*args, **kwargs):
    return subprocess.run(args, check=True, text=True, timeout=30, **kwargs)


def request(address, protocol, port=None):
    family = socket.AF_INET6 if ":" in address else socket.AF_INET
    kind = socket.SOCK_STREAM if protocol == "tcp" else socket.SOCK_DGRAM
    with socket.socket(family, kind) as stream:
        stream.settimeout(2)  # Test policy: cap each unreachable local fixture.
        stream.connect((address, port or (18080 if protocol == "tcp" else 18081)))
        stream.sendall(b"GET / HTTP/1.0\r\n\r\n" if protocol == "tcp" else b"fixture\n")
        return b"fixture" in stream.recv(4096)


def serve(args):
    class TCP(socketserver.BaseRequestHandler):
        def handle(self):
            self.request.recv(4096)
            self.request.sendall(b"HTTP/1.0 200 OK\r\nContent-Length: 8\r\n\r\nfixture\n")

    class UDP(socketserver.BaseRequestHandler):
        def handle(self):
            _, stream = self.request
            stream.sendto(b"fixture\n", self.client_address)

    print("namespace-ready", flush=True)
    assert input() == "start"
    servers = []
    addresses = [item["local"] for interface in json.loads(run("ip", "-j", "address", capture_output=True).stdout)
                 for item in interface["addr_info"] if item["scope"] != "link"]
    # Bind each UDP destination separately so replies retain its source IP.
    # A wildcard UDP socket would choose the interface's primary address.
    bindings = [("0.0.0.0", socketserver.TCPServer, TCP, args.port), ("::", socketserver.TCPServer, TCP, args.port)]
    bindings += [(address, socketserver.UDPServer, UDP, args.port + 1) for address in addresses]
    for address, base, handler, port in bindings:
        family = socket.AF_INET6 if ":" in address else socket.AF_INET
        class Server(base):
            address_family = family
            allow_reuse_address = True

            def server_bind(self):
                if self.address_family == socket.AF_INET6:
                    self.socket.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 1)
                super().server_bind()

        server = Server((address, port), handler)
        servers.append(server)
        threading.Thread(target=server.serve_forever, daemon=True).start()
    print("services-ready", flush=True)
    sys.stdin.read()


def probe(args):
    if args.hold:
        # Watch before checking so an address/route transition cannot be
        # missed. QEMU uses a site-scope prefix which networkd's IPv6
        # "routable" classification does not accept. A UDP connect sends no
        # data and verifies that the kernel can select a usable IPv6 source
        # and route to this fixture; the socket matrix tests actual traffic.
        monitor = subprocess.Popen(["ip", "-6", "monitor", "address", "route"], stdout=subprocess.PIPE)
        deadline = time.monotonic() + 20  # Fixture policy, below run()'s 30-second cap.
        try:
            while True:
                try:
                    with socket.socket(socket.AF_INET6, socket.SOCK_DGRAM) as stream:
                        stream.connect(("2601::2", 18081))
                        assert stream.getsockname()[0] != "::"
                    break
                except OSError:
                    remaining = deadline - time.monotonic()
                    assert remaining > 0 and select.select([monitor.stdout], [], [], remaining)[0], \
                        "No usable IPv6 source and route before fixture deadline"
                    assert os.read(monitor.stdout.fileno(), 65536), "IPv6 route monitor exited"
        finally:
            monitor.terminate()
            monitor.wait(timeout=5)
        print(json.dumps({"guest_ipv6_addresses": json.loads(run("ip", "-j", "-6", "address", capture_output=True).stdout),
                          "guest_ipv6_routes": json.loads(run("ip", "-j", "-6", "route", capture_output=True).stdout),
                          "guest_cpu_count": os.cpu_count(),
                          "guest_memory_bytes": sum(int(item["size"]) for item in json.loads(run(
                              "lsmem", "--bytes", "--json", "--output", "SIZE", capture_output=True).stdout)["memory"])}), flush=True)
    if args.uid is not None:
        assert os.getuid() == args.uid
        status = Path("/proc/self/status").read_text().splitlines()
        assert next(line for line in status if line.startswith("CapEff:")).split()[1] == "0000000000000000"
    failures = []
    for label, address, allowed in json.loads(args.cases):
        for protocol in ["tcp", "udp"]:
            error_message = None
            try:
                reached = request(address, protocol, args.port + int(protocol == "udp"))
            except OSError as error:
                reached = False
                error_message = str(error)
            result = {"case": label, "protocol": protocol, "reachable": reached,
                      "pass": reached == allowed, "error": error_message}
            print(json.dumps(result), flush=True)
            if not result["pass"]:
                failures.append(result)
    if args.dns:
        for transport in [[], ["+tcp"]]:
            for name, record, expected in [("public.test", "A", "11.1.0.2"), ("lan.test", "A", "10.23.0.2"),
                                            ("public6.test", "AAAA", "2601::2"), ("lan6.test", "AAAA", "2600::20")]:
                answer = run("dig", "+short", "+tries=1", "+timeout=2", *transport,
                             "@169.254.1.1", name, record, capture_output=True).stdout.strip()
                passed = answer == expected
                print(json.dumps({"case": "dns-" + name, "tcp": bool(transport), "pass": passed}), flush=True)
                if not passed:
                    failures.append(answer)
        for name, allowed in [("public.test", True), ("lan.test", False),
                              ("public6.test", True), ("lan6.test", False)]:
            result = subprocess.run(["curl", "-q", "--noproxy", "*", "--max-time", "3",
                                     "-fsS", f"http://{name}:18080/"], capture_output=True, text=True, timeout=5)
            passed = (result.returncode == 0 and result.stdout == "fixture\n") == allowed
            print(json.dumps({"case": "dns-destination-" + name, "pass": passed}), flush=True)
            if not passed:
                failures.append(name)
    server = None
    if args.hold:
        server = subprocess.Popen([sys.executable, __file__, "serve", "--port", "18082"],
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        assert server.stdout.readline().strip() == "namespace-ready"
        server.stdin.write("start\n")
        server.stdin.flush()
        assert server.stdout.readline().strip() == "services-ready"
        assert request("127.0.0.1", "tcp", 18082)
        assert request("127.0.0.1", "udp", 18083)
    print(json.dumps({"probe_complete": True, "failures": len(failures)}), flush=True)
    if server:
        try:
            assert input() == "finish"
        finally:
            server.stdin.close()
            server.wait(timeout=30)
    return int(bool(failures))


def lab(args):
    assert os.getuid() == 0, "Run in a rootless user namespace"
    assert os.readlink("/proc/self/ns/net") != args.host_net, "Refusing host network namespace"
    assert [item["ifname"] for item in json.loads(run("ip", "-j", "link", capture_output=True).stdout)] == ["lo"]
    script = str(Path(__file__).resolve())
    children = []
    with tempfile.TemporaryDirectory(prefix="vm-run-isolation.", dir=args.scratch_root) as scratch:
        scratch = Path(scratch)
        try:
            peer = subprocess.Popen(["unshare", "--net", sys.executable, script, "serve"],
                                    stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
            children.append(peer)
            assert peer.stdout.readline().strip() == "namespace-ready"
            run("ip", "link", "set", "lo", "up")
            run("ip", "link", "add", "uplink", "type", "veth", "peer", "name", "peer0")
            run("ip", "link", "set", "peer0", "netns", str(peer.pid))
            peer_cmd = ["nsenter", "-t", str(peer.pid), "-n", "--"]
            for prefix, interface, v4, v6 in [([], "uplink", "11.0.0.10/24", "2600::10/64"),
                                             (peer_cmd, "peer0", "11.0.0.1/24", "2600::1/64")]:
                run(*prefix, "ip", "link", "set", "lo", "up")
                run(*prefix, "ip", "link", "set", interface, "up")
                run(*prefix, "ip", "address", "add", v4, "dev", interface)
                run(*prefix, "ip", "-6", "address", "add", v6, "dev", interface, "nodad")
            run("ip", "route", "add", "default", "via", "11.0.0.1")
            run("ip", "-6", "route", "add", "default", "via", "2600::1")
            for address in ["10.23.0.2/32", "172.23.0.2/32", "192.168.23.2/32", "100.100.1.2/32",
                            "169.254.2.1/32", "169.254.1.1/32", "10.0.2.2/32",
                            "fd00::10/128", "fd7a:115c:a1e0::10/128"]:
                run("ip", "address", "add", address, "dev", "lo")
            for address in ["11.0.0.20/24", "2600::20/64", "11.1.0.2/32", "2601::2/128",
                            "198.18.0.2/32", "11.2.0.2/32", "2602::2/128"]:
                run(*peer_cmd, "ip", "address", "add", address, "dev", "peer0",
                    *(["nodad"] if ":" in address else []))
            peer.stdin.write("start\n")
            peer.stdin.flush()
            assert peer.stdout.readline().strip() == "services-ready"
            host = subprocess.Popen([sys.executable, script, "serve"], stdin=subprocess.PIPE,
                                    stdout=subprocess.PIPE, text=True)
            children.append(host)
            assert host.stdout.readline().strip() == "namespace-ready"
            host.stdin.write("start\n")
            host.stdin.flush()
            assert host.stdout.readline().strip() == "services-ready"
            dns_log = (scratch / "dns.log").open("w+")
            dns = subprocess.Popen([*peer_cmd, "dnsmasq", "--no-daemon", "--conf-file=/dev/null",
                                    "--no-resolv", "--no-hosts", "--bind-interfaces", "--user=root",
                                    "--address=/public.test/11.1.0.2", "--address=/lan.test/10.23.0.2",
                                    "--address=/public6.test/2601::2", "--address=/lan6.test/2600::20"],
                                   stdout=dns_log, stderr=subprocess.STDOUT)
            children.append(dns)
            result = run("dig", "+short", "+tries=2", "+timeout=2", "@11.0.0.1", "public.test", "A",
                         capture_output=True)
            assert result.stdout.strip() == "11.1.0.2", dns_log.read()
            resolv = scratch / "resolv.conf"
            resolv.write_text("nameserver 11.0.0.1\n")
            run("mount", "--bind", str(resolv), "/etc/resolv.conf")
            cases = [("public-v4", "11.1.0.2", True), ("host-v4", "11.0.0.10", False),
                     ("gateway-v4", "11.0.0.1", False), ("lan-global-v4", "11.0.0.20", False),
                     ("lan-10", "10.23.0.2", False), ("lan-172", "172.23.0.2", False),
                     ("lan-192", "192.168.23.2", False), ("tailnet-v4", "100.100.1.2", False),
                     ("link-local-v4", "169.254.2.1", False), ("host-loopback-v4", "127.0.0.1", False),
                     ("guest-gateway", "10.0.2.2", False), ("dns-other-port", "169.254.1.1", False),
                     ("ipv4-mapped-private", "::ffff:10.23.0.2", False),
                     ("fakedns-exception", "198.18.0.2", True),
                     ("public-v6", "2601::2", True), ("host-v6", "2600::10", False),
                     ("lan-global-v6", "2600::20", False), ("ula-v6", "fd00::10", False),
                     ("tailnet-v6", "fd7a:115c:a1e0::10", False), ("host-loopback-v6", "::1", False)]
            for label, address, _ in cases:
                for protocol in ["tcp", "udp"]:
                    try:
                        assert request(address, protocol)
                    except (OSError, AssertionError) as error:
                        raise RuntimeError(f"Broken fixture: {label} {protocol}") from error
            print("All TCP/UDP fixture positive controls passed", flush=True)
            public_cases = [case for case in cases if case[0] in ["public-v4", "public-v6"]]
            print("Outer pasta transport positive controls:", flush=True)
            run("pasta",
                "--config-net", "--no-map-gw", "-t", "none", "-u", "none", "-T", "none", "-U", "none",
                "--", sys.executable, script, "probe", "--cases", json.dumps(public_cases))
            fixtures = scratch / "fixtures"
            fixtures.mkdir()
            shutil.copyfile(script, fixtures / "probe.py")
            env = os.environ | {"XDG_CACHE_HOME": str(scratch), "XDG_DATA_HOME": str(scratch)}
            command = [args.launcher, args.template, "-p", f"{fixtures}:ro", "--", "python3", "-u",
                       "/work/fixtures/probe.py", "probe", "--cases", json.dumps(cases), "--dns", "--hold"]
            vm = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, env=env)
            children.append(vm)
            failures = 0
            while True:
                line = vm.stdout.readline()
                assert line, "Guest exited before reporting results"
                print("guest " + line.strip(), flush=True)
                report = json.loads(line)
                if report.get("probe_complete"):
                    failures += report["failures"]
                    break
            dirs = list((scratch / "vm-run").glob(args.template + "-*"))
            assert len(dirs) == 1
            holder = None
            vmm = None
            for entry in Path("/proc").iterdir():
                if not entry.name.isdecimal():
                    continue
                try:
                    words = (entry / "cmdline").read_bytes().split(b"\0")
                    if words[0] == ("vm-run-holder:" + str(dirs[0])).encode():
                        holder = entry.name
                    executable = (entry / "exe").resolve().name
                    # Libvirt changes QEMU's cwd; its fw_cfg file still
                    # identifies the exact run through the public-key path.
                    run_key = ("file=" + str(dirs[0] / "key.pub")).encode()
                    if "qemu-system" in executable and (
                        (entry / "cwd").resolve() == dirs[0]
                        or any(run_key in word for word in words)
                    ):
                        vmm = entry.name
                except (FileNotFoundError, PermissionError, ProcessLookupError):
                    continue
            assert holder and vmm, "Missing VM or namespace holder"
            assert os.readlink(f"/proc/{holder}/ns/net") != os.readlink("/proc/self/ns/net")
            namespace = ["nsenter", "-t", vmm, "-U", "-n", "--preserve-credentials", "--"]
            denied = subprocess.run([*namespace, "nft", "list", "table", "inet", "vm_run"],
                                    capture_output=True, text=True, timeout=10)
            assert denied.returncode != 0 and "Operation not permitted" in denied.stderr
            print("VMM user cannot administer nftables", flush=True)
            inbound = [("inbound-host-port", "11.0.0.10", False), ("inbound-guest-address", "10.0.2.15", False)]
            run(*peer_cmd, sys.executable, script, "probe", "--port", "18082", "--cases", json.dumps(inbound))
            print("Guest listeners passed local controls and remained unreachable from outside", flush=True)
            print(run(*namespace, "ip", "-6", "address", capture_output=True).stdout)
            print(run(*namespace, "ip", "-6", "route", capture_output=True).stdout)
            print("Owning user namespace public controls:", flush=True)
            run("nsenter", "-t", holder, "-U", "-n", "--preserve-credentials", "--",
                sys.executable, script, "probe", "--cases", json.dumps(public_cases))
            filtered_cases = [case for case in cases if "loopback" not in case[0]]
            print("Unprivileged VMM namespace probes:", flush=True)
            checked = subprocess.run([*namespace, sys.executable, script, "probe", "--uid", "1000",
                                      "--cases", json.dumps(filtered_cases)], timeout=120)
            failures += int(checked.returncode != 0)
            # The configured policy takes one route snapshot when the VM starts.
            # Reproduce the documented gap without touching the real host routes.
            run("ip", "route", "add", "11.2.0.0/24", "via", "11.0.0.1")
            run("ip", "-6", "route", "add", "2602::/64", "via", "2600::1")
            print("Documented gap: new LAN routes after startup remain reachable:", flush=True)
            run(*namespace, sys.executable, script, "probe", "--uid", "1000", "--cases", json.dumps([
                ("new-lan-v4-after-start", "11.2.0.2", True), ("new-lan-v6-after-start", "2602::2", True)]))
            print(run("nsenter", "-t", holder, "-U", "-n", "--preserve-credentials", "--",
                      "nft", "-n", "list", "chain", "inet", "vm_run", "output", capture_output=True).stdout)
            vm.stdin.write("finish\n")
            vm.stdin.flush()
            failures += int(vm.wait(timeout=30) != 0)
            assert not failures, f"Isolation matrix failed: {failures}"
            print("Isolation matrix passed (dual-stack guest and namespace boundary; documented route-change gap reproduced)", flush=True)
        finally:
            # Use the launcher's lifecycle API for only this lab's instances.
            for directory in scratch.glob("vm-run/*"):
                if directory.is_dir():
                    subprocess.run([args.launcher, "stop", directory.name], env=env,
                                   timeout=30, check=False, capture_output=True)
            for child in reversed(children):
                if child.stdin and not child.stdin.closed:
                    child.stdin.close()
                if child.poll() is None:
                    child.terminate()
                child.wait(timeout=30)


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("mode", choices=["lab", "serve", "probe"])
parser.add_argument("--launcher")
parser.add_argument("--template", default="qemu")
parser.add_argument("--host-net")
parser.add_argument("--scratch-root")
parser.add_argument("--cases")
parser.add_argument("--uid", type=int)
parser.add_argument("--dns", action="store_true")
parser.add_argument("--hold", action="store_true")
parser.add_argument("--port", type=int, default=18080)
arguments = parser.parse_args()
if arguments.mode == "serve":
    serve(arguments)
elif arguments.mode == "probe":
    sys.exit(probe(arguments))
else:
    lab(arguments)
