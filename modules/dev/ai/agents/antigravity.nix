{
  flake.modules.homeManager.antigravity = { pkgs, ... }: {
    persistence.directories = [ ".gemini" ];
    programs = {
      antigravity-cli = {
        enable = true;
        # Updates come from nixpkgs, whose package leaves agy's own updater on.
        package = pkgs.symlinkJoin {
          inherit (pkgs.antigravity-cli) pname version meta;
          paths = [ pkgs.antigravity-cli ];
          nativeBuildInputs = [ pkgs.makeWrapper ];
          postBuild = ''
            wrapProgram $out/bin/agy --set AGY_CLI_DISABLE_AUTO_UPDATE true
          '';
        };
        enableMcpIntegration = true;
        # Telemetry has no setting: interactive agy keeps the choice with the
        # Google account (`/config`). Only `agy acp` has a flag, which acpx and
        # Paseo pass.
      };
    };
    skills.destinations.gemini = ".gemini/skills";
  };
}
