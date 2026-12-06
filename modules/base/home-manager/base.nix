{
  flake.modules.homeManager.base =
    { pkgs, ... }:
    {
      home.packages = with pkgs; [
        iputils
        patch
        traceroute
      ];
    };
}
