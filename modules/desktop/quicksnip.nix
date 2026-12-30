{ inputs, ... }:
{
  flake-file.inputs.quicksnip.url = "github:yuxqiu/quicksnip-nix";

  flake.modules.homeManager.quicksnip = {
    imports = [ inputs.quicksnip.homeManagerModules.default ];

    programs.quicksnip = {
      enable = true;
      settings = {
        Search = {
          engine = "google";
          open_in = "newtab";
        };
        Selection = {
          style = "rectangle";
        };
        Translation = {
          target_lang = "zh-CN";
          open_in = "newtab";
        };
        AI = {
          provider = "chatgpt";
          open_in = "newtab";
        };
        Lens = {
          open_in = "newtab";
        };
        Smart = {
          ai_threshold = 15;
          open_in = "newtab";
        };
        # Window that "sidebar" mode focuses with `wlrctl window focus`, which
        # matches the app id; Firefox's is "firefox".
        Browser = {
          class = "firefox";
        };
      };
    };

    wayland.windowManager.niri.settings.binds."Mod+E" = {
      _props.hotkey-overlay-title = "QuickSnip";
      spawn = "quicksnip";
    };
  };
}
