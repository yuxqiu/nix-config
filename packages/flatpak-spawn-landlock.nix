{
  lib,
  util-linux,
  writeShellApplication,
}:

# Stands in for `flatpak-spawn --sandbox` in an app sandbox that is not a real
# Flatpak, where glycin, GNOME's image library, starts each image decoder with
# it. The real one asks Flatpak to start the installed app again. This one runs
# the command in place, where Landlock lets it open only programs, libraries
# and system settings: none of the app's files. It does not cut the command off
# from the network, sockets or devices already open; the app's sandbox decides
# those.
writeShellApplication {
  name = "flatpak-spawn";
  # The command itself is `prlimit ... DECODER`.
  runtimeInputs = [ util-linux ];
  text = ''
    sandbox=
    while [[ $1 == --* ]]; do
      case $1 in
        --sandbox) sandbox=1 ;;
        # Open files are inherited, and glycin kills the command itself.
        --watch-bus | --forward-fd=*) ;;
        --directory=*) cd "''${1#--directory=}" ;;
        *)
          echo "flatpak-spawn: $1 is not supported here" >&2
          exit 1
          ;;
      esac
      shift
    done
    if [[ -z $sandbox ]]; then
      echo "flatpak-spawn: only --sandbox is supported here" >&2
      exit 1
    fi
    exec setpriv --no-new-privs --landlock-access fs \
      --landlock-rule path-beneath:execute,read-file,read-dir:/nix/store \
      --landlock-rule path-beneath:execute,read-file,read-dir:/usr \
      --landlock-rule path-beneath:read-file,read-dir:/etc \
      --landlock-rule path-beneath:read-file,write-file:/dev/null \
      -- "$@"
  '';
  meta = {
    description = "Minimal flatpak-spawn --sandbox for sandboxes other than Flatpak, confining the command with Landlock";
    platforms = lib.platforms.linux;
  };
}
