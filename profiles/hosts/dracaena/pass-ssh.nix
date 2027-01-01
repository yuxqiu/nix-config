{
  # Run it as root (`ssh -t root@dracaena pass-ssh KEY...`): snowflake has no
  # sudo, and a hijacked agent could fake the login link in its terminal.
  flake.modules.nixos.dracaena =
    { config, ... }:
    {
      programs.pass-ssh = {
        user = "snowflake";
        agentSocket = config.home-manager.users.snowflake.services.ssh-agent.socket;
      };
    };
}
