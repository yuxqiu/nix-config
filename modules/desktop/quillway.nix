{ inputs, ... }:
{
  flake-file.inputs = {
    quillway.url = "github:yuxqiu/quillway?ref=v0.1.9";
    # Declared so that every input that has its own rust-overlay shares one.
    rust-overlay.url = "github:oxalica/rust-overlay";
  };

  flake.modules.homeManager.quillway =
    { config, ... }:
    {
      imports = [ inputs.quillway.homeManagerModules.default ];
      persistence.directories = [ ".local/share/quillway" ];

      services.quillway = {
        enable = true;
        settings.ui.opacity = config.stylix.opacity.popups;
        # Unload the model after 5 min idle to free VRAM/RAM.
        settings.model.extra_args = [
          "--sleep-idle-seconds"
          "300"
        ];
      };

      # Mod+Space is taken by the DMS launcher.
      wayland.windowManager.niri.settings.binds."Mod+Shift+Space" = {
        _props.hotkey-overlay-title = "Quillway Rewrite";
        spawn = [
          "quillway"
          "toggle"
        ];
      };
    };
}
