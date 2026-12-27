{
  flake.modules.nixos.cedrus =
    { pkgs, ... }:
    {
      hardware.cpu.intel.npu.enable = true;
      hardware.cpu.intel.updateMicrocode = true;
      hardware.sensor.iio.enable = true;

      # enable hardware decoding
      hardware.graphics.extraPackages = with pkgs; [
        intel-media-driver
        vpl-gpu-rt
        intel-compute-runtime
      ];
    };
}
