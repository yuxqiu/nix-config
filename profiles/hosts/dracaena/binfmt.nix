{
  flake.modules.nixos.dracaena = {
    # Lets agents here build cedrus's (x86_64) packages to check an update,
    # under QEMU user-mode emulation (RUNBOOK, "Check every host on a small
    # machine"); the module also adds x86_64-linux to the daemon's
    # extra-platforms. Accepted: any x86_64 program now runs on this host
    # through QEMU, as the user who starts it.
    boot.binfmt.emulatedSystems = [ "x86_64-linux" ];
  };
}
