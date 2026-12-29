#!/usr/bin/env python3
"""Validate the pinned CH driver's filesystem-device capability without booting."""

import argparse
import json
import os
import select
import signal
import subprocess
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path

import libvirt


def main(args):
    assert os.geteuid() != 0, "use the rootless driver"
    artifacts = json.loads(args.artifacts.read_text())
    config = json.loads(Path(artifacts["configuration"]).read_text())["templates"][
        "offline"
    ]
    with tempfile.TemporaryDirectory(prefix="vm-ch-driver.", dir="/tmp") as directory:
        root = Path(directory)
        for key, name in (
            ("XDG_RUNTIME_DIR", "run"),
            ("XDG_CONFIG_HOME", "cfg"),
            ("XDG_CACHE_HOME", "cache"),
            ("XDG_DATA_HOME", "data"),
        ):
            (root / name).mkdir(mode=0o700)
            os.environ[key] = str(root / name)
        os.environ["PATH"] = (
            str(args.cloud_hypervisor.parent) + ":" + os.environ["PATH"]
        )
        os.environ["DBUS_SESSION_BUS_ADDRESS"] = "unix:path=" + str(
            root / "no-session-bus"
        )
        os.environ["DBUS_SYSTEM_BUS_ADDRESS"] = "unix:path=" + str(
            root / "no-system-bus"
        )
        control = root / "control"
        control.mkdir(mode=0o700)
        conf = root / "virtchd.conf"
        conf.write_text(
            f'unix_sock_dir = "{control}"\nlog_outputs = "1:file:{root}/daemon.log"\n'
        )
        pidfile = root / "daemon.pid"
        subprocess.run(
            [
                artifacts["libvirt"] + "/bin/virtchd",
                "-d",
                "-f",
                str(conf),
                "-p",
                str(pidfile),
            ],
            check=True,
            timeout=60,
        )
        pid = int(pidfile.read_text())
        descriptor = os.pidfd_open(pid)
        connection = None
        try:
            connection = libvirt.open(
                "ch+unix:///session?socket=" + str(control / "virtchd-sock")
            )
            domain = ET.Element("domain", type="kvm")
            ET.SubElement(domain, "name").text = "filesystem-proof"
            ET.SubElement(domain, "memory", unit="MiB").text = "1024"
            ET.SubElement(domain, "vcpu").text = "1"
            os_node = ET.SubElement(domain, "os")
            ET.SubElement(os_node, "type", arch="x86_64").text = "hvm"
            ET.SubElement(os_node, "kernel").text = config["kernel"]
            ET.SubElement(os_node, "initrd").text = config["initrd"]
            devices = ET.SubElement(domain, "devices")
            ET.SubElement(devices, "emulator").text = str(args.cloud_hypervisor)
            filesystem = ET.SubElement(
                devices, "filesystem", type="mount", accessmode="passthrough"
            )
            ET.SubElement(filesystem, "driver", type="virtiofs")
            ET.SubElement(filesystem, "source", dir=str(root))
            ET.SubElement(filesystem, "target", dir="work")
            try:
                accepted = connection.defineXMLFlags(
                    ET.tostring(domain, encoding="unicode"),
                    libvirt.VIR_DOMAIN_DEFINE_VALIDATE,
                )
            except libvirt.libvirtError as error:
                assert error.get_error_code() == libvirt.VIR_ERR_CONFIG_UNSUPPORTED, (
                    str(error)
                )
                assert "filesystem" in str(error), str(error)
                print("Confirmed libvirt CH driver gate: " + str(error))
            else:
                accepted.undefine()
                raise AssertionError(
                    "Filesystem support changed; revisit the source-based integration gate"
                )
            assert not connection.listAllDomains(), "driver probe left a domain behind"
        finally:
            if connection is not None:
                connection.close()
            os.kill(pid, signal.SIGTERM)
            poller = select.poll()
            poller.register(descriptor, select.POLLIN)
            assert poller.poll(60000), "driver daemon cleanup deadline"
            os.close(descriptor)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("artifacts", type=Path)
    parser.add_argument("cloud_hypervisor", type=Path)
    main(parser.parse_args())
