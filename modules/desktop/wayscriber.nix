{
  flake.modules.homeManager.wayscriber =
    { pkgs, ... }:
    {
      home.packages = with pkgs; [ wayscriber ];
    };
}
