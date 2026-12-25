# VM test: the sshd module's host keys (modules/services/sshd.nix) on an
# ephemeral root whose storage starts empty, as on a freshly installed host.
# sshd must make its keys on the storage at first boot, run, and present the
# same key after a reboot.
{
  pkgs,
  nixosEphemeralRoot,
  nixosBase,
  genericBase,
  nixosSshd,
}:
let
  storage = "/disk";
in
pkgs.testers.runNixOSTest {
  name = "sshd";
  # Measured 135 s under TCG (no KVM); about four times that.
  globalTimeout = 600;

  nodes.machine =
    { lib, ... }:
    {
      imports = [
        nixosEphemeralRoot
        genericBase
        nixosBase
        nixosSshd
      ];
      # As in tests/ephemeral-root.nix: a tmpfs root, a second disk as the
      # storage.
      virtualisation.emptyDiskImages = [ 1024 ];
      virtualisation.fileSystems."/" = lib.mkForce {
        device = "none";
        fsType = "tmpfs";
        options = [ "mode=755" ];
      };
      virtualisation.fileSystems.${storage} = {
        device = "/dev/vdb";
        fsType = "ext4";
        autoFormat = true;
        neededForBoot = true;
      };
      persistence.storage = storage;
    };

  testScript = ''
    machine.wait_for_unit("multi-user.target")

    with subtest("first boot on empty storage: keys made on the storage, sshd runs"):
        machine.succeed("systemctl is-active sshd")
        modes = machine.succeed("stat -c '%a %U' ${storage}/etc/ssh/ssh_host_*_key").split("\n")
        assert [m for m in modes if m] == ["600 root"] * 3, modes
        before = machine.succeed("ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key")

    with subtest("after a reboot: the same key, sshd runs"):
        machine.shutdown()
        machine.start()
        machine.wait_for_unit("multi-user.target")
        machine.succeed("systemctl is-active sshd")
        after = machine.succeed("ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key")
        assert before == after, (before, after)
  '';
}
