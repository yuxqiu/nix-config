{
  flake.modules.homeManager.proton-pass-cli =
    { pkgs, ... }:
    {
      home.packages = [
        # Its own variable: it ignores DO_NOT_TRACK (pass-cli/src/telemetry/mod.rs).
        (pkgs.symlinkJoin {
          inherit (pkgs.proton-pass-cli) pname version meta;
          paths = [ pkgs.proton-pass-cli ];
          nativeBuildInputs = [ pkgs.makeWrapper ];
          postBuild = ''
            wrapProgram $out/bin/pass-cli --set PROTON_PASS_DISABLE_TELEMETRY 1
          '';
        })
      ];
    };
}
