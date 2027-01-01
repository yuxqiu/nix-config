{
  # OpenSSH's own agent for a host without a desktop, where nobody is there
  # to answer sshure (ssh-agent.nix). It starts with the user manager (at boot
  # for a lingering user); shells and user services find it in SSH_AUTH_SOCK.
  #
  # Accepted risk: it signs without asking, for any process of the user, so a
  # hijacked agent can log in and push wherever the loaded keys can. It cannot
  # read a loaded key out of the agent. Load only keys made for this.
  flake.modules.homeManager.openssh-agent = {
    services.ssh-agent.enable = true;
  };
}
