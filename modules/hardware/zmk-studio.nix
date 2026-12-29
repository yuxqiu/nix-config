{
  # Sandboxed: a web page in a window, with access to the keyboard.
  flake.modules.homeManager.zmk-studio =
    { pkgs, ... }:
    {
      programs.nix-bwrapper.apps.zmk-studio = {
        package = pkgs.zmk-studio;
        # Not on Flathub.
        flathubManifest = null;
        permissions = [
          "--socket=wayland"
          "--device=dri"
          # Keyboards connected over Bluetooth; USB is not granted.
          "--system-talk-name=org.bluez"
        ];
        # Its identifier in tauri.conf.json.
        bwrapper.app.id = "dev.zmk.studio";
      };
    };
}
