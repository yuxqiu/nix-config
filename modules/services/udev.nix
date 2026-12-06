{
  flake.modules.nixos.udev = {
    # Off: nothing here orders itself after it, and it delays boot until
    # udev has processed every device.
    systemd.services.systemd-udev-settle.enable = false;
  };
}
