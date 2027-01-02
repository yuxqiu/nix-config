# Code review tools: hunk and tuicr review local diffs, tongs is an inbox of
# open pull requests across the scanned repos.
{ inputs, ... }:
{
  flake.modules.homeManager.review =
    { pkgs, ... }:
    {
      persistence.directories = [
        # tongs: config.toml (scan root, theme) and unsubmitted review drafts.
        ".config/tongs"
        ".local/share/tongs"
        # tuicr: saved review sessions (comments, reviewed marks).
        ".local/share/tuicr"
      ];

      home.packages = [
        # Updates come from nixpkgs, so the startup check against npm only costs
        # a request.
        (pkgs.symlinkJoin {
          inherit (pkgs.hunk) pname version meta;
          paths = [ pkgs.hunk ];
          nativeBuildInputs = [ pkgs.makeWrapper ];
          postBuild = ''
            wrapProgram $out/bin/hunk --set HUNK_DISABLE_UPDATE_NOTICE 1
          '';
        })
        inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.tongs
      ];

      skills.sources.hunk = "${pkgs.hunk}/share/skills/hunk";

      programs.tuicr = {
        enable = true;
        # Updates come from nixpkgs, so the startup check against GitHub
        # releases only costs a request.
        settings.no_update_check = true;
      };
    };
}
