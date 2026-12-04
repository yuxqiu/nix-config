{
  # Rex runs as snowflake's user service (homeManager.rex); lingering keeps
  # it running with nobody logged in on this headless host.
  flake.modules.nixos.dracaena = {
    users.users.snowflake.linger = true;
  };

  # The guard rewrites TERM for ssh run inside a Rex terminal; nobody sshes
  # onward from Rex terminals here, and programs.ssh is off for snowflake.
  flake.modules.homeManager.dracaena = {
    programs.rex.sshGuard = false;

    # This node is tagged (tag:server), so it has no owning person and Rex's
    # default owner-only admission would admit nobody (the server refuses to
    # start). This admits every caller with a tailnet identity, people and
    # tagged machines alike, that the tailnet ACL lets reach port 7297; the
    # ACL is the only gate to a shell as snowflake. The Home Manager module
    # has no option for the flag (the NixOS module's `tailnetAllowIdentified`).
    services.rex.extraArgs = [ "--tailnet-allow-identified" ];
  };
}
