{ inputs, ... }:
{
  flake-file.inputs.nix-update-git.url = "github:yuxqiu/nix-update-git?ref=v0.10.0";

  flake.modules.homeManager.nix-update = {
    imports = [ inputs.nix-update-git.homeManagerModules.default ];
    programs.nix-update-git.enable = true;
  };
}
