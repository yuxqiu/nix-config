{
  flake.modules.nixos.usbguard = {
    services.usbguard = {
      enable = true;
      implicitPolicyTarget = "block";
      IPCAllowedGroups = [ "usbguard" ];
      dbus.enable = true;
    };

    users.groups.usbguard = { };
  };

  flake.modules.homeManager.usbguard =
    { pkgs, ... }:
    {
      home.packages = [ pkgs.usbguard-notifier ];

      systemd.user.services.usbguard-notifier = {
        Unit = {
          Description = "USBGuard notification daemon";
          After = [ "graphical-session.target" ];
        };
        Service = {
          ExecStart = "${pkgs.usbguard-notifier}/bin/usbguard-notifier -w";
          Restart = "on-failure";
          # 5 restarts 5 s apart take 25 s, past systemd's default start
          # limit (5 starts in 10 s, DefaultStartLimitBurst and
          # DefaultStartLimitIntervalSec), so repeated crashes are retried
          # rather than leaving the service stopped.
          RestartSec = 5;
        };
        Install = {
          WantedBy = [ "graphical-session.target" ];
        };
      };
    };
}
