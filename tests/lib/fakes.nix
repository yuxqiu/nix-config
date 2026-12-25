# Fixtures shared by the sops-pq and sops-pq-install VM tests.
{
  pkgs,
  nixosSops,
  genericBase,
}:
rec {
  sshKeys = import (pkgs.path + "/nixos/tests/ssh-keys.nix") pkgs;
  # The sops module's default sops.age.keyFile.
  keyFile = "/var/lib/sops-nix/key.txt";

  # What every host runs: the base module, one secret from a file the test
  # delivers at run time (outside the store, as a redeploy would), root over
  # SSH.
  hostConfig = {
    # genericBase declares the `persistence` options the sops module sets.
    imports = [
      nixosSops
      genericBase
    ];
    services.openssh.enable = true;
    users.users.root.openssh.authorizedKeys.keys = [ sshKeys.snakeOilEd25519PublicKey ];
    sops.defaultSopsFile = "/etc/test-secrets/host.yaml";
    sops.validateSopsFiles = false;
    sops.secrets.greeting = { };
  };

  # SOPS_EDITOR for creating a secrets file: replaces its content.
  writeGreeting = pkgs.writeShellScript "write-greeting" ''
    echo "greeting: hello" > "$1"
  '';

  # Proton Pass with one item: the admin key at /root/admin.txt. Logs every
  # call to /tmp/pass-log; a session exists while /tmp/pass-session does.
  fakePassCli = pkgs.writeShellScriptBin "pass-cli" ''
    echo "$*" >> /tmp/pass-log
    case "$1" in
      info) [ -e /tmp/pass-session ] ;;
      login) touch /tmp/pass-session ;;
      logout) rm /tmp/pass-session ;;
      item)
        [ -e /tmp/pass-session ] || { echo "not logged in" >&2; exit 1; }
        [ "$*" = "item view --vault-name sops --item-title age-admin --field key" ] || exit 2
        cat /root/admin.txt
        ;;
      *) exit 2 ;;
    esac
  '';

  # sops-tools reading the admin key from the fake Proton Pass.
  sops-tools = pkgs.callPackage ../../packages/sops-tools.nix { proton-pass-cli = fakePassCli; };

  # The hostFacts of a host without an ephemeral root and without user secrets. A
  # test writes it, with the fields it changes, to /root/host-facts.json.
  hostFacts = {
    inherit keyFile;
    storage = null;
    keptPaths = [ ];
    secretsNeededForUsers = [ ];
    # A disko layout with one disk, of the machine running the test.
    diskoDisks = [ "sd" ];
    inherit (pkgs.stdenv.hostPlatform) system;
  };

  # os-install, os-bootstrap and os-flash take `nix` from PATH. The test has
  # no flake: the host's hostFacts come from /root/host-facts.json,
  # evaluating its system succeeds and `flake archive` names a fake store
  # path. Every call is logged to /tmp/nix-args; any other attribute fails.
  fakeNix = pkgs.writeShellScriptBin "nix" ''
    printf '%s\n' "$*" >> /tmp/nix-args
    case "$*" in
      "flake archive --json .") echo '{"path":"/nix/store/fake-flake"}'; exit ;;
    esac
    for arg in "$@"; do
      case "$arg" in
        .#nixosConfigurations.*.config.hostFacts) exec cat /root/host-facts.json ;;
        .#nixosConfigurations.*.config.system.build.toplevel.drvPath) echo /nix/store/fake.drv; exit ;;
        .#*) echo "fake nix: unexpected attribute $arg" >&2; exit 1 ;;
      esac
    done
    echo "fake nix: no attribute in: $*" >&2
    exit 1
  '';
}
