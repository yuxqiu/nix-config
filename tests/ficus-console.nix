# VM test: ficus's USB serial console (profiles/hosts/ficus/console.nix).
# The kernel's dummy_hcd module provides a USB device controller connected to
# a USB host controller on the same machine, so one VM plays both ends: the
# gadget side is ficus, and the host side's /dev/ttyACM0 stands in for the
# laptop. The test checks that the gadget and its login prompt come up when
# the controller appears, that a wrong password is refused, that root's
# password gives a root shell, and that stopping the service removes the
# gadget.
{
  pkgs,
  nixosConsole,
}:
let
  password = "test-password";
  # Logs in over the laptop's end of the serial link and runs one command.
  login = pkgs.writeScript "serial-login" ''
    #!${pkgs.expect}/bin/expect -f
    set timeout 30
    set pw [lindex $argv 0]
    set port [open /dev/ttyACM0 r+]
    fconfigure $port -mode 115200,n,8,1 -translation binary -buffering none
    spawn -open $port
    send "\r"
    # A login left half-way by an earlier run may be waiting for a password:
    # an empty one fails it and brings the login prompt back.
    expect {
      "login:" { send "root\r" }
      "Password:" { send "\r"; exp_continue }
      timeout { exit 2 }
    }
    expect "Password:" { send "$pw\r" } timeout { exit 3 }
    # Typed ahead, the command waits in the terminal for the shell. Its echo
    # shows the unexpanded text, so only the shell prints "marker-42".
    send "echo marker-\$((40+2))\r"
    expect {
      "Login incorrect" { exit 10 }
      "marker-42" { send "exit\r"; exit 0 }
      timeout { exit 4 }
    }
  '';
in
pkgs.testers.runNixOSTest {
  name = "ficus-console";
  globalTimeout = 600;

  nodes.machine = {
    imports = [ nixosConsole ];
    users.mutableUsers = false;
    users.users.root.hashedPasswordFile = "${pkgs.runCommand "password-hash" { }
      "${pkgs.mkpasswd}/bin/mkpasswd -m yescrypt ${password} > $out"
    }";
  };

  testScript = ''
    from datetime import timedelta

    machine.wait_for_unit("multi-user.target")
    machine.succeed("modprobe dummy_hcd")
    # wait_for_unit fails at once on a unit with no job yet; udev queues
    # the start only after it has handled the new controller.
    machine.wait_until_succeeds("systemctl is-active usb-gadget.service", timeout=timedelta(seconds=60))

    with subtest("the login prompt comes up on the gadget's serial port"):
        machine.wait_until_succeeds("systemctl is-active serial-getty@ttyGS0.service", timeout=timedelta(seconds=60))
        machine.wait_until_succeeds("test -c /dev/ttyACM0", timeout=timedelta(seconds=60))

    with subtest("a wrong password is refused"):
        status, out = machine.execute("${login} wrong-password")
        assert status == 10, f"expected 'Login incorrect' (10), got {status}: {out}"

    with subtest("root's password gives a root shell"):
        machine.succeed("${login} ${password}")

    with subtest("stopping the service removes the gadget"):
        machine.succeed("systemctl stop usb-gadget.service")
        machine.fail("test -e /sys/kernel/config/usb_gadget/ficus")
  '';
}
