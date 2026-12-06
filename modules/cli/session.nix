{
  flake.modules.homeManager.session =
    { config, ... }:
    {
      home.sessionVariables = {
        DO_NOT_TRACK = "1";
      };

      home.sessionPath = [
        "${config.home.homeDirectory}/.local/bin"
      ];
    };
}
