{
  flake.modules.homeManager.vscode =
    {
      pkgs,
      config,
      lib,
      ...
    }:
    lib.mkIf (config.dev.languages ? solidity) {
      programs.vscode.profiles.default.extensions = [ pkgs.vscode-marketplace.juanblanco.solidity ];
    };
}
