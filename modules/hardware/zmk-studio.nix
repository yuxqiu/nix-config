{
  flake.modules.homeManager.zmk-studio =
    { pkgs, ... }:
    {
      home.packages = [ pkgs.zmk-studio ];
    };
}
