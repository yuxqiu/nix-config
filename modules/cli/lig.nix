{ inputs, ... }:
{
  flake.modules.homeManager.lig =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      c = config.lib.stylix.colors.withHashtag;
      upstream = inputs.lig.packages.${pkgs.stdenv.hostPlatform.system}.default;
      upstreamChecksHaveGit = lib.any (p: lib.getName p == "git") (upstream.nativeCheckInputs or [ ]);
    in
    {
      imports = [ inputs.lig.homeModules.default ];
      persistence.directories = [ ".local/state/lig" ];

      warnings = lib.optional upstreamChecksHaveGit ''
        lig.nix: lig's flake package now has git in nativeCheckInputs.
        Remove the programs.lig.package override and this warning.
      '';

      # The engine's `git add` tests run `git`, which upstream's package
      # leaves out of the build (only its dev shell has it).
      programs.lig.package = upstream.overrideAttrs (old: {
        nativeCheckInputs = (old.nativeCheckInputs or [ ]) ++ [ pkgs.git ];
      });

      # Lig's history owns Ctrl+R; an empty command stops fzf binding it
      # (fzf's Ctrl+T and Alt+C stay).
      programs.fzf.historyWidget.command = "";

      programs.lig = {
        enable = true;
        settings = {
          # The stylix monospace font is a Nerd Font; skip lig's fc-list probe.
          ui.icons = "nerd";
          # niri's Mod is Alt and Mod+R switches column width, so the default
          # Alt+R never reaches the terminal.
          keys.folder_history = [ "ctrl-alt-r" ];
          # oh-my-zsh's z plugin (Zsh-z) completes its own arguments. With lig's
          # popup also open, the Enter after a Tab-completed `z dir ` picks a
          # subfolder instead of running.
          behavior.disabled_commands = [ "z" ];
          # Stylix palette, but keep the terminal's own background (and its
          # opacity/blur), as in fzf.nix.
          colors = {
            bg = "default";
            border_bg = "default";
            fg = c.base05;
            selected_bg = c.base02;
            selected_fg = c.base05;
            description_fg = c.base04;
            selected_description_fg = c.base05;
            match_fg = c.base0D;
            border_fg = c.base03;
            scrollbar_fg = c.base02;
            scrollbar_thumb = c.base04;
            info_fg = c.base04;
          };
        };
      };
    };
}
