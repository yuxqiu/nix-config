{
  flake.modules.nixos.bluetooth =
    { config, ... }:
    {
      persistence.directories = [
        # bluetooth.service's StateDirectoryMode= sets the mode at every start.
        {
          directory = "/var/lib/bluetooth";
          mode = config.persistence.programSetsMode;
        }
      ];
      hardware.bluetooth = {
        enable = true;
        powerOnBoot = false;
      };
      # blueman plus its D-Bus-activated org.blueman.Mechanism system service,
      # which the manager and applet call for privileged actions.
      services.blueman.enable = true;

      home-manager.sharedModules = [
        {
          # Hide blueman's system-wide XDG autostart entry for the tray applet
          # (/etc/xdg/autostart/blueman.desktop). blueman-manager is still
          # available on demand.
          xdg.configFile."autostart/blueman.desktop".text = ''
            [Desktop Entry]
            Type=Application
            Name=Blueman Applet
            Hidden=true
          '';
        }
      ];
    };
}
