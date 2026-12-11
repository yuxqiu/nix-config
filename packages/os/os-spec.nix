# Enters a specialisation of the selected system generation, or leaves
# it with `base`, until the next reboot: `test` leaves the boot entries
# alone. The active name comes from /etc/specialisation
# (modules/base/nixos/specialisation.nix).
{ writeShellApplication, coreutils }:
writeShellApplication {
  name = "os-spec";
  runtimeInputs = [ coreutils ];
  text = ''
    profile=/nix/var/nix/profiles/system
    active="$(cat /etc/specialisation 2>/dev/null || echo base)"
    case $# in
      0)
        for name in base $(ls "$profile/specialisation" 2>/dev/null); do
          if [ "$name" = "$active" ]; then echo "* $name"; else echo "  $name"; fi
        done
        ;;
      1)
        if [ "$1" = base ]; then
          toplevel="$profile"
        else
          toplevel="$profile/specialisation/$1"
          if [ ! -e "$toplevel" ]; then
            echo "os-spec: no specialisation '$1' in $(readlink "$profile"); run os-spec to list them" >&2
            exit 1
          fi
        fi
        # From PATH: sudo is a setuid wrapper.
        sudo "$toplevel/bin/switch-to-configuration" test
        ;;
      *)
        echo "Usage: os-spec [base|<specialisation>]" >&2
        exit 1
        ;;
    esac
  '';
}
