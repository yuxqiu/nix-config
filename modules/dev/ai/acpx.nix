{ inputs, ... }:
{
  # Lets an agent or a script run another coding agent over the Agent Client
  # Protocol: `acpx claude exec "..."`.
  flake.modules.homeManager.acpx =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (inputs.self.packages.${pkgs.stdenv.hostPlatform.system}) acpx;
    in
    {
      # sessions
      persistence.directories = [ ".acpx" ];
      home.packages = [ acpx ];

      # Claude Code and Codex speak the protocol only through an adapter, which
      # acpx otherwise downloads with npx at each start. nixpkgs' adapters run
      # its claude-code and codex, the ones installed here. Antigravity has its
      # own server in agy; acpx looks for Google's separate download instead.
      # OpenCode and Devin need no entry: acpx starts the installed
      # `opencode acp` and `devin acp`.
      home.file.".acpx/config.json".text = builtins.toJSON {
        agents = {
          antigravity.argv = [
            "agy"
            "acp"
            "--disable-telemetry"
          ];
          claude = {
            argv = [ (lib.getExe pkgs.claude-agent-acp) ];
            # The adapter's default is nixpkgs' own Claude Code.
            env.CLAUDE_CODE_EXECUTABLE = lib.getExe config.programs.claude-code.package;
          };
          codex.argv = [ (lib.getExe pkgs.codex-acp) ];
        };
      };

      skills.sources.acpx = "${acpx}/lib/acpx/skills";
    };
}
