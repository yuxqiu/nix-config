{
  # Run it as root (`ssh -t root@dracaena pass-ssh KEY...`): bot has no
  # sudo, and a hijacked agent could fake the login link in its terminal.
  flake.modules.nixos.dracaena =
    { config, ... }:
    {
      programs.pass-ssh = {
        user = "bot";
        agentSocket = config.home-manager.users.bot.services.ssh-agent.socket;
      };
    };
}
