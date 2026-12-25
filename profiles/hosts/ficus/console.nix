{
  flake.modules.nixos.ficus =
    { pkgs, ... }:
    let
      # Kernel configfs gadget API (docs.kernel.org/usb/gadget_configfs.html).
      gadget = "/sys/kernel/config/usb_gadget/ficus";
    in
    {
      # The USB-C port that powers the Pi also works as a serial port for the
      # computer at its other end (/dev/ttyACM0 on Linux): a root login where
      # there is no known network, e.g. to add the local Wi-Fi. The Pi 4
      # device tree puts that port's controller (dwc2) in peripheral mode
      # (bcm2711-rpi-4-b.dts includes bcm283x-rpi-usb-peripheral.dtsi).
      # Login asks for root's password (password.nix).
      boot.kernelModules = [ "libcomposite" ];

      # udev starts the gadget service once the USB device controller exists
      # (the controller may register after boot), and the login prompt once
      # the gadget's serial port exists. The systemd tag lets udev start
      # units for a device (systemd.device(5), SYSTEMD_WANTS).
      services.udev.extraRules = ''
        SUBSYSTEM=="udc", ACTION=="add", TAG+="systemd", ENV{SYSTEMD_WANTS}+="usb-gadget.service"
        SUBSYSTEM=="tty", KERNEL=="ttyGS0", ACTION=="add", TAG+="systemd", ENV{SYSTEMD_WANTS}+="serial-getty@ttyGS0.service"
      '';

      # The gadget is one USB serial port (the standard CDC ACM class, so the
      # computer needs no extra driver; Linux names it /dev/ttyACM0). Its
      # Pi end is /dev/ttyGS0, where the login prompt runs.
      systemd.services.usb-gadget = {
        description = "USB serial console gadget on the USB-C port";
        requires = [ "sys-kernel-config.mount" ];
        after = [ "sys-kernel-config.mount" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        path = [ pkgs.coreutils ];
        script = ''
          udcs=(/sys/class/udc/*)
          if [ "''${#udcs[@]}" -ne 1 ] || [ ! -e "''${udcs[0]}" ]; then
            echo "expected one USB device controller, found: ''${udcs[*]}" >&2
            exit 1
          fi
          mkdir ${gadget}
          cd ${gadget}
          # Linux Foundation, "Multifunction Composite Gadget" (usb.ids).
          echo 0x1d6b > idVendor
          echo 0x0104 > idProduct
          mkdir strings/0x409
          echo ficus > strings/0x409/product
          mkdir configs/c.1
          mkdir functions/acm.GS0
          ln -s functions/acm.GS0 configs/c.1/
          basename "''${udcs[0]}" > UDC
        '';
        # Teardown in the reverse order of creation: configfs refuses to
        # remove a directory that is still in use. It runs after a failed
        # start too, and removes only what exists, so a start that stopped
        # halfway can be retried.
        postStop = ''
          [ -d ${gadget} ] || exit 0
          cd ${gadget}
          [ -z "$(cat UDC)" ] || echo "" > UDC
          [ ! -L configs/c.1/acm.GS0 ] || rm configs/c.1/acm.GS0
          for dir in configs/c.1 functions/acm.GS0 strings/0x409; do
            [ ! -d "$dir" ] || rmdir "$dir"
          done
          cd /
          rmdir ${gadget}
        '';
      };
    };
}
