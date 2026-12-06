{
  flake.modules.homeManager.mattpocock-skills =
    { lib, pkgs, ... }:
    let
      mattpocock-skills = pkgs.stdenvNoCC.mkDerivation rec {
        pname = "mattpocock-skills";
        version = "1.3.2";

        src = pkgs.fetchFromGitHub {
          owner = "mattpocock";
          repo = "skills";
          rev = "v${version}";
          hash = "sha256-ej0ATi0BWaAx+83dBwgCQxr9J2L2qEwKhUIeIRJ03Go=";
        };

        dontBuild = true;

        # Only the engineering skills, one directory per skill.
        installPhase = ''
          runHook preInstall
          cp -r skills/engineering "$out"
          runHook postInstall
        '';

        meta = {
          description = "Matt Pocock's engineering skills for coding agents";
          homepage = "https://github.com/mattpocock/skills";
          license = lib.licenses.mit;
          platforms = lib.platforms.all;
        };
      };
    in
    {
      skills.sources.mattpocock-skills = mattpocock-skills;
    };
}
