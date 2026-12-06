{
  flake.modules.homeManager.flamegraph =
    { pkgs, ... }:
    {
      home.packages = [ pkgs.cargo-flamegraph ];
    };
}
