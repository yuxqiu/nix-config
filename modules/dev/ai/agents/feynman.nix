{ inputs, ... }:
{
  flake.modules.homeManager.feynman =
    { pkgs, ... }:
    {
      persistence.directories = [
        # model logins, settings, sessions
        ".feynman"
        # alphaXiv login and paper annotations
        ".ahub"
      ];
      home.packages = [ inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.feynman ];
    };
}
