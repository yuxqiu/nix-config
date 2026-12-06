{
  flake.modules.nixos.steam = { lib, pkgs, ... }: {
    home-manager.sharedModules = [
      {
        persistence.directories = [
          ".steam"
          {
            directory = ".local/share/Steam";
            mode = "0700";
          }
        ];
      }
    ];
    # programs.steam sets this to true (nixpkgs programs/steam.nix, not as a
    # default, hence mkForce). Its udev rules give the active session hidraw
    # on whole vendors such as 8BitDo (2dc8) and Cypress (04b4), whose
    # keyboards would then be readable by any of the user's processes. Owner
    # plays without controllers; games still read keyboard and mouse as usual.
    hardware.steam-hardware.enable = lib.mkForce false;

    programs.steam = {
      enable = true;
      package = pkgs.steam.override {
        extraArgs = "-system-composer";
      };
      extraCompatPackages = with pkgs; [
        proton-ge-bin
      ];
      # nixpkgs' defaults, written out so the closed ports stay visible and a
      # changed default can't open them.
      remotePlay.openFirewall = false;
      dedicatedServer.openFirewall = false;
      localNetworkGameTransfers.openFirewall = false;
    };

    # 32-bit games play sound through the 32-bit build of ALSA's PipeWire
    # plugin, which this adds.
    services.pipewire.alsa.support32Bit = true;
  };
}
