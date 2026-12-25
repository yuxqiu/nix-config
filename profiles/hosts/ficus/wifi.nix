{
  flake.modules.nixos.ficus =
    { pkgs, ... }:
    {
      # Firmware for the on-board Wi-Fi chip (BCM43455, driver brcmfmac),
      # without the rest of linux-firmware. NetworkManager (nixos.nm) runs
      # both links; its default route metrics are 100 for Ethernet and 600 for
      # Wi-Fi (NetworkManager src/core/devices/nm-device.c,
      # nm_device_get_route_metric_default), so Wi-Fi carries traffic only
      # when Ethernet is down. Networks are added with nmcli and kept in
      # /etc/NetworkManager/system-connections (persisted by nixos.nm).
      hardware.firmware = [ pkgs.raspberrypiWirelessFirmware ];
    };
}
