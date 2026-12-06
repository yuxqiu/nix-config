{
  flake.modules.homeManager.disktree =
    { pkgs, ... }:
    {
      home.packages = [ pkgs.disktree ];
    };
}
