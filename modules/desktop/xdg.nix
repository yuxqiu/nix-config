{
  flake.modules.homeManager.xdg =
    { pkgs, ... }:
    {
      home.packages = with pkgs; [
        desktop-file-utils
        xdg-utils
      ];

      xdg.enable = true;
      xdg.userDirs.enable = true;
      xdg.autostart.enable = true;
      xdg.mime.enable = true;
      xdg.mimeApps.enable = true;
      xdg.terminal-exec.enable = true;
    };

  flake.modules.nixos.xdg = {
    # Home Manager's dconf.settings (Stylix's GTK theme and colour scheme,
    # nautilus.nix) is written through the dconf D-Bus service this installs;
    # Home Manager's dconf module requires it on NixOS.
    programs.dconf.enable = true;
  };
}
