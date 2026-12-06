{
  flake.modules.nixos.pipewire = {
    home-manager.sharedModules = [
      {
        persistence.directories = [
          {
            directory = ".local/state/wireplumber";
            mode = "0700";
          }
        ];
      }
    ];
    services.pipewire = {
      enable = true;
      alsa.enable = true;
      pulse.enable = true;
    };

    security.rtkit.enable = true;
  };
}
