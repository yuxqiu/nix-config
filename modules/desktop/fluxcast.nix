{ inputs, ... }:
{
  flake.modules.homeManager.fluxcast =
    { pkgs, ... }:
    {
      home.packages = [ inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.fluxcast ];
    };

  flake.modules.nixos.fluxcast = {
    # Wi-Fi Display's default RTSP port (WFD_RTSP_PORT in FluxCast's
    # src/wfd/constants.py), where the TV, as the sink, opens the session. It
    # arrives over the Wi-Fi Direct group interface, which wpa_supplicant names
    # p2p-<wifi interface>-<n>. Open it with `firewall-port fluxcast open`.
    networking.firewall.onDemandPorts.fluxcast = {
      tcp = [ 7236 ];
      interfaces = [ "p2p-+" ];
    };
  };
}
