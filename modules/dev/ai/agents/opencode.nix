{ inputs, ... }:
{
  flake.modules.homeManager.opencode =
    {
      config,
      options,
      lib,
      ...
    }:
    let
      # Stylix's opencode target writes its theme to themes/stylix.json and
      # selects it through programs.opencode.tui, but OpenCode 2 reads
      # settings only from cli.json (programs.opencode.cli); it still loads
      # themes/*.json.
      stylixTheme = options ? stylix && config.stylix.targets.opencode.enable;
      stylixTarget = builtins.readFile "${inputs.stylix}/modules/opencode/hm.nix";
    in
    {
      persistence.directories = [ ".local/share/opencode" ];
      programs.opencode = {
        enable = true;
        enableMcpIntegration = true;
        mutableSettings = true;
        settings.autoupdate = false;
        context = config.agents-md.content;
        cli = {
          attention = {
            notifications = true;
            sound = false;
          };
        }
        // lib.optionalAttrs stylixTheme { theme.name = "stylix"; };
        tui = lib.mkIf stylixTheme (lib.mkForce { });
      };

      warnings = lib.optional (stylixTheme && !lib.hasInfix "tui = " stylixTarget) ''
        opencode.nix: Stylix's opencode target no longer sets programs.opencode.tui.
        If it now selects its theme through programs.opencode.cli, remove
        stylixTheme, stylixTarget, cli.theme.name, the tui override and this warning.
      '';

      skills.destinations.opencode = ".config/opencode/skills";
    };
}
