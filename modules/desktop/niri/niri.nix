{
  flake.modules.homeManager.niri =
    {
      config,
      lib,
      osConfig,
      ...
    }:
    {
      persistence.directories = [
        {
          directory = ".local/share/keyrings";
          mode = "0700";
        }
      ];

      wayland.windowManager.niri = {
        enable = true;
        # The portals and niri's user units come from the NixOS side
        # (flake.modules.nixos.niri).
        portalPackage = null;
        systemd.enable = false;
        # Validates config.kdl with the niri NixOS runs. Home Manager also
        # links it into home.packages; package = null would drop that link
        # but also the validation, which needs a package.
        package = osConfig.programs.niri.package;
      };

      wayland.windowManager.niri.settings._children = lib.mkAfter [
        {
          window-rule = {
            match._props."app-id" = "gcr-prompter";
            background-effect.blur = true;
            opacity = config.stylix.opacity.popups;
          };
        }
      ];
    };

  # programs.niri also sets up the portals (gnome, gtk, and gnome-keyring
  # for Secret; FileChooser goes through xdg-desktop-portal-gnome, which
  # uses Nautilus, by default) and the gnome-keyring daemon. PAM unlocks the
  # keyring at a password login; a fingerprint login (login.fprintAuth) has
  # no password to unlock it with, so it stays locked until the first app
  # asks for a secret and its prompt takes the password.
  flake.modules.nixos.niri = {
    programs.niri.enable = true;
    # gnome-keyring brings gcr's SSH agent along; Home Manager's ssh-agent
    # (flake.modules.homeManager.ssh-agent) is the one SSH_AUTH_SOCK names.
    services.gnome.gcr-ssh-agent.enable = false;
  };
}
