# The permission rules of modules/desktop/nix-bwrapper, evaluated only.
{ lib, runCommand }:
let
  permissionSet = import ../modules/desktop/nix-bwrapper/_permissions.nix { inherit lib; };
  manifestFlags = [
    "--share=network"
    "--socket=wayland"
    "--socket=fallback-x11"
    "--socket=x11"
    "--device=dri"
    "--filesystem=xdg-download"
    "--filesystem=xdg-config/example:ro"
    "--persist=.example"
    "--own-name=org.example.*"
    "--system-talk-name=org.example.System"
  ];
  convert =
    flags:
    permissionSet.toBwrapper {
      folderRoots = {
        "~" = "$HOME";
        xdg-download = "/home/alice/Downloads";
        xdg-config = "$HOME/.config";
      };
      permissions = permissionSet.fromFlags flags;
    };
  flathub = changes: convert (manifestFlags ++ changes);
  rejectedOf = flags: (convert flags).rejected;

  failures = lib.runTests {
    testFlathubAccepted = {
      expr = (flathub [ ]).rejected;
      expected = [ ];
    };
    testFlathubGrants = {
      expr = { inherit (flathub [ ]) module wayland devices; };
      expected = {
        wayland = true;
        devices = [ "/dev/dri" ];
        module = {
          fhsenv.opts = {
            unshareNet = false;
            unshareIpc = true;
          };
          sockets = {
            pulseaudio = false;
            cups = false;
          };
          mounts = {
            read = [ "$HOME/.config/example" ];
            # No mode suffix means read-write.
            readWrite = [ "/home/alice/Downloads" ];
            sandbox = [
              {
                name = ".example";
                path = "$HOME/.example";
              }
            ];
          };
          dbus = {
            session = {
              talks = [ ];
              owns = [ "org.example.*" ];
            };
            system.talks = [ "org.example.System" ];
          };
        };
      };
    };
    testNarrowed = {
      expr =
        let
          narrowed = flathub [
            "--unshare=network"
            "--nosocket=wayland"
            "--nosocket=fallback-x11"
            "--nosocket=x11"
            "--nodevice=dri"
            "--device=camera"
            "--nofilesystem=xdg-config/example"
            "--system-no-talk-name=org.example.System"
          ];
        in
        {
          inherit (narrowed) rejected wayland devices;
          inherit (narrowed.module.fhsenv.opts) unshareNet;
          inherit (narrowed.module.mounts) read;
          inherit (narrowed.module.dbus) system;
        };
      expected = {
        rejected = [ ];
        wayland = false;
        devices = [ "/dev/video*" ];
        unshareNet = true;
        read = [ ];
        system.talks = [ ];
      };
    };
    testNothingByDefault = {
      expr = (convert [ ]).devices;
      expected = [ ];
    };
    testRejected = {
      expr = rejectedOf [
        "--socket=ssh-auth"
        "--socket=fallback-x11"
        "--socket=x11"
        "--device=all"
        "--device=if:all:!has-input-device"
        "--allow=devel"
        "--filesystem=home"
        "--filesystem=~"
        "--filesystem=host:ro"
      ];
      expected = [
        "--nosocket=fallback-x11"
        "--nosocket=ssh-auth"
        "--nosocket=x11"
        "--nodevice=all"
        "--nodevice=if:all:!has-input-device"
        "--disallow=devel"
        "--nofilesystem=home"
        "--nofilesystem=host"
        "--nofilesystem=~"
      ];
    };
    # Would run in the launcher, outside the sandbox.
    testShellSyntaxRejected = {
      expr = rejectedOf [
        "--filesystem=~/$(id)"
        "--talk-name=org.example.`id`"
        "--persist=a\"b"
      ];
      expected = [
        "--persist=a\"b"
        "--nofilesystem=~/$(id)"
        "--no-talk-name=org.example.`id`"
      ];
    };
    testUnknownFlagFails = {
      expr = (builtins.tryEval (rejectedOf [ "--no-socket=wayland" ])).success;
      expected = false;
    };
  };
in
if failures == [ ] then
  runCommand "nix-bwrapper-permissions" { } "touch $out"
else
  throw "nix-bwrapper-permissions: ${lib.generators.toPretty { } failures}"
