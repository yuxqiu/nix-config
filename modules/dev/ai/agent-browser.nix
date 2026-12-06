{ inputs, ... }:
{
  flake.modules.homeManager.agent-browser =
    { lib, pkgs, ... }:
    let
      # agent-browser launching chrome-headless-shell, so it is always headless and
      # `--headed` has no effect.
      agent-browser-headless-shell = pkgs.symlinkJoin {
        name = "agent-browser";
        paths = [ pkgs.agent-browser ];
        nativeBuildInputs = [ pkgs.makeWrapper ];
        postBuild = ''
          wrapProgram $out/bin/agent-browser \
            --set AGENT_BROWSER_EXECUTABLE_PATH ${
              lib.getExe inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.chrome-headless-shell
            }
        '';
      };
    in
    {
      home.packages = [ agent-browser-headless-shell ];

      skills.sources.agent-browser = "${pkgs.agent-browser}/skills";
    };
}
