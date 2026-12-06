{
  flake.modules.homeManager.lowfi =
    { pkgs, ... }:
    {
      home.packages = [
        pkgs.lowfi
      ];
    };
}
