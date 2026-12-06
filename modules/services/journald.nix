{
  flake.modules.nixos.journald = {
    # Don't broadcast emerg-level messages to every terminal (journald
    # default: yes, journald.conf(5)).
    services.journald.settings.Journal.ForwardToWall = "no";
  };
}
