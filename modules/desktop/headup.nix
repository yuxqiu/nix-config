{ inputs, ... }:
{
  flake-file.inputs.headup.url = "github:yuxqiu/headup?ref=v0.5.3";

  flake.modules.homeManager.headup = {
    imports = [ inputs.headup.homeManagerModules.default ];

    services.headup.enable = true;
  };
}
