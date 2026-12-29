{
  flake.modules.nixos.localsend = {
    # LocalSend's default port, TCP for transfers and UDP for multicast
    # discovery. Closed by default; `firewall-port localsend open` opens it until
    # the next reboot or firewall reload.
    networking.firewall.onDemandPorts.localsend = {
      tcp = [ 53317 ];
      udp = [ 53317 ];
    };
  };

  # Sandboxed: accepts connections from every device on the network.
  flake.modules.homeManager.localsend =
    { lib, pkgs, ... }:
    let
      # LocalSend's Flatpak packaging, read for its app ID and permissions only.
      flathubPackaging = pkgs.fetchFromGitHub {
        owner = "flathub";
        repo = "org.localsend.localsend_app";
        rev = "eb49b6af51a181d7481329f3a8f5242bb93ddb0e"; # follow:branch master
        hash = "sha256-EwYAPmahytBOIhNO+4ybpUtPYOI+jYfRoJq/P4a4KbE=";
      };
    in
    {
      programs.nix-bwrapper.apps.localsend = {
        package = pkgs.localsend;
        flathubManifest = "${flathubPackaging}/org.localsend.localsend_app.yml";
        permissions = [
          # NetworkManager would also let it change connections and read Wi-Fi
          # passwords; the rules below only let it read the network's state.
          "--system-no-talk-name=org.freedesktop.NetworkManager"
          "--system-no-talk-name=org.freedesktop.hostname1"
        ];
        bwrapper = {
          app.runScript = "localsend_app";
          # The command is named after the app here. After the desktop file is
          # copied (1000), before its commands are checked (mkAfter, 1500).
          fhsenv.extraInstallCmds = lib.mkOrder 1250 ''
            sed -i 's/^Exec=localsend_app/Exec=localsend/' $out/share/applications/*.desktop
          '';
          # It looks for its addresses again when the network changes.
          dbus.system = {
            calls = [
              "org.freedesktop.NetworkManager=org.freedesktop.DBus.ObjectManager.GetManagedObjects@/org/freedesktop"
            ];
            broadcasts = [ "org.freedesktop.NetworkManager=org.freedesktop.DBus.*@/org/freedesktop/*" ];
          };
        };
      };
    };
}
