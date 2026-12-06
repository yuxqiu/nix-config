{
  flake.modules.homeManager.multi-agent-research =
    { lib, pkgs, ... }:
    let
      # The repository has no release tags.
      src = pkgs.fetchFromGitHub {
        owner = "google-gemini";
        repo = "demolab";
        rev = "6a5e364114af46a31afd64f833a41e3d83271da6"; # follow:branch main
        hash = "sha256-Mbhmr/V9as9LFfl132EhD9MR2Hngi1ApmUEMDgeXF3Y=";
      };
      multi-agent-research = pkgs.stdenvNoCC.mkDerivation {
        pname = "multi-agent-research";
        version = "unstable-2026-11-27";

        inherit src;

        dontBuild = true;

        # Only the deep-research skill, renamed so it doesn't clash with the
        # built-in deep-research workflow in Claude Code.
        installPhase = ''
          runHook preInstall
          mkdir -p "$out"
          cp -r skills/deep-research "$out/multi-agent-research"
          substituteInPlace "$out/multi-agent-research/SKILL.md" \
            --replace-fail 'name: deep-research' 'name: multi-agent-research'
          runHook postInstall
        '';

        meta = {
          description = "Gemini DemoLab's multi-agent deep-research skill";
          homepage = "https://github.com/google-gemini/demolab";
          license = lib.licenses.asl20;
          platforms = lib.platforms.all;
        };
      };
    in
    {
      skills.sources.multi-agent-research = multi-agent-research;
    };
}
