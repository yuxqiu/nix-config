{
  # Sandboxed: closed source, always online and fed by other people.
  flake.modules.homeManager.slack =
    { pkgs, ... }:
    let
      # Slack's Flatpak packaging, read for its app ID and permissions only.
      flathubPackaging = pkgs.fetchFromGitHub {
        owner = "flathub";
        repo = "com.slack.Slack";
        rev = "e10098ca09a454bbbb9b658f92516e53abc1ecbc"; # follow:branch master
        hash = "sha256-5RtJnFC47xeBGJXLSqkh5YZl4yTQTSvL99AtK0DbuLM=";
      };
    in
    {
      # The login.
      persistence.directories = [
        {
          directory = ".bwrapper/slack/config/Slack";
          mode = "0700";
        }
      ];

      programs.nix-bwrapper.apps.slack = {
        package = pkgs.slack;
        flathubManifest = "${flathubPackaging}/com.slack.Slack.yaml";
        permissions = [
          "--nodevice=all"
          "--device=dri"
          "--device=camera"
          # The keyring: any app with access can read every app's secrets.
          "--no-talk-name=org.freedesktop.secrets"
          "--no-talk-name=org.kde.kwalletd5"
          "--no-talk-name=org.kde.kwalletd6"
          "--system-no-talk-name=org.freedesktop.login1"
          "--system-no-talk-name=org.freedesktop.UPower"
        ];
        bwrapper = {
          # For Chromium's own process sandbox.
          fhsenv.opts.allowNestedUserNamespaces = true;
        };
      };
    };
}
