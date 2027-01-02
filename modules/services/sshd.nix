{
  # OpenSSH for a host reached over the network: root logs in with the
  # owner's key only.
  flake.modules.nixos.sshd =
    { config, ... }:
    {
      # The host keys sshd uses, so clients' known_hosts keeps matching. As
      # symlinks into the storage (preservation's own form for them,
      # docs/src/impermanence-migration.md): on empty storage sshd-keygen
      # removes an empty key before it makes one, which a bind-mounted file
      # refuses (EBUSY), and ssh-keygen creates the target with mode 0600.
      persistence.files = map (key: {
        file = key.path;
        how = "symlink";
        configureParent = true;
      }) config.services.openssh.hostKeys;

      services.openssh.enable = true;
      # Port 22 is open on every interface (written out, though it is the
      # upstream default): it is the way in when Tailscale is down. Accepted
      # risk: anyone who reaches the host reaches sshd, which takes keys
      # only (docs/THREAT_MODEL.md).
      services.openssh.openFirewall = true;
      services.openssh.settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        # A host may give root a password for its console; over SSH root
        # logs in with keys only.
        PermitRootLogin = "prohibit-password";
      };
      users.users.root.openssh.authorizedKeys.keys = [
        config.identity.keys."general-ssh"
      ];

      # mosh-server, which a mosh client starts over SSH and then reaches on a
      # UDP port from 60000 to 61000, open on every interface (written out,
      # though it is the upstream default). Accepted risk: anyone who reaches
      # the host reaches a running mosh-server, which takes only packets
      # encrypted with its session's key (docs/THREAT_MODEL.md).
      programs.mosh = {
        enable = true;
        openFirewall = true;
        # No setgid utempter wrapper; `who` does not list mosh sessions.
        withUtempter = false;
      };

      # OpenSSH serves the host, so Tailscale SSH stays off: its browser
      # check would hang non-interactive ssh (deploys, git fetch). `up`
      # flags apply only on first join; `set` turns it off on a live node.
      services.tailscale.extraSetFlags = [ "--ssh=false" ];
    };
}
