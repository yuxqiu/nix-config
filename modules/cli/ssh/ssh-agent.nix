{ inputs, ... }:
{
  flake-file.inputs = {
    sshure.url = "github:yuxqiu/sshure?ref=v0.1.6";
    # Declared so that every input that has its own rust-overlay shares one.
    rust-overlay.url = "github:oxalica/rust-overlay";
  };

  flake.modules.homeManager.ssh-agent =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    {
      imports = [ inputs.sshure.homeManagerModules.default ];

      # sshure asks before every use of a key: in the terminal the request
      # came from, or, for programs outside wrapped terminals, in seahorse's
      # askpass window. Keys stay loaded across suspend; each use still
      # needs a yes.
      services.sshure = {
        enable = true;
        # Interactive shells start inside `sshure wrap`. Its line goes first
        # in .zshenv, so it wraps before Lig's own pty from .zshrc.
        shellHook = true;
        askpass = "${pkgs.seahorse}/libexec/seahorse/ssh-askpass";
      };

      wayland.windowManager.niri.settings._children = lib.mkAfter [
        {
          window-rule = {
            match._props."app-id" = "ssh-askpass";
            background-effect.blur = true;
            opacity = config.stylix.opacity.popups;
          };
        }
      ];
    };
}
