{ inputs, ... }:
{
  flake-file.inputs.llm-agents-nix.url = "github:numtide/llm-agents.nix";

  flake.modules.homeManager.agentsview =
    { pkgs, ... }:
    let
      # https://github.com/kenn-io/agentsview#privacy: no PostHog telemetry and no
      # update check. The price lists it downloads have no switch
      # (docs/DECISIONS.md).
      wrappedAgentsview = pkgs.symlinkJoin {
        name = "agentsview";
        paths = [ inputs.llm-agents-nix.packages.${pkgs.stdenv.hostPlatform.system}.agentsview ];
        nativeBuildInputs = [ pkgs.makeWrapper ];
        postBuild = ''
          wrapProgram $out/bin/agentsview \
            --set AGENTSVIEW_TELEMETRY_ENABLED 0 \
            --set AGENTSVIEW_DISABLE_UPDATE_CHECK 1
        '';
      };
    in
    {
      home.packages = [ wrappedAgentsview ];
    };
}
