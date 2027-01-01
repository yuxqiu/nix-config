{
  flake.modules.nixos.cedrus = {
    programs.pass-ssh = {
      user = "yuxqiu";
      # sshure's fixed socket (its src/socket_dir.rs); its Home Manager module
      # has no option for it.
      agentSocket = "sshure/agent.sock";
    };
  };
}
