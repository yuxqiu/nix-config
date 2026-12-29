{ inputs, ... }:
{
  flake.modules.homeManager.nix-update = {
    imports = [ inputs.nix-update-git.homeManagerModules.default ];
    programs.nix-update-git.enable = true;
  };
}
