# Enters a specialisation of the selected system generation, or leaves
# it with `base`, until the next reboot: `test` leaves the boot entries
# alone. The active name comes from /etc/specialisation
# (modules/base/nixos/specialisation.nix).
{
  callPackage,
  writeShellApplication,
  coreutils,
}:
callPackage ../../lib/completion { } (writeShellApplication {
  name = "os-spec";
  runtimeInputs = [ coreutils ];
  text = ''
    profile=/nix/var/nix/profiles/system
    active="$(cat /etc/specialisation 2>/dev/null || echo base)"
    # base and the selected generation's specialisations, one per line.
    names() {
      echo base
      ls "$profile/specialisation" 2>/dev/null || true
    }

    # `os-spec __complete WORD...` (lib/completion/completion.zsh): the names, the
    # running one described as active.
    if [ "''${1-}" = __complete ]; then
      if [ $# -eq 2 ]; then
        names | while read -r name; do
          if [ "$name" = "$active" ]; then
            printf '%s\t%s\n' "$name" active
          else
            printf '%s\t%s\n' "$name" "enter until reboot"
          fi
        done
      fi
      exit 0
    fi

    case $# in
      0)
        names | while read -r name; do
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
})
