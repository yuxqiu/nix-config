{ inputs, ... }:
{
  flake.modules.nixos.cedrus =
    { pkgs, ... }:
    let
      # The package homeManager.rex's service runs (the Rex module's default).
      rexBin = "${inputs.rex.packages.${pkgs.stdenv.hostPlatform.system}.rex}/bin/rex";
    in
    {
      # Terminals opened from the phone have nobody at the desk to answer
      # OpenSnitch prompts: allow the server and the shells it starts. Programs
      # run from those shells have the shell as their parent and still prompt.
      services.opensnitch.rules = {
        rex-server = {
          name = "rex-server";
          enabled = true;
          action = "allow";
          duration = "always";
          operator = {
            type = "simple";
            operand = "process.path";
            data = rexBin;
          };
        };
        rex-terminals = {
          name = "rex-terminals";
          enabled = true;
          action = "allow";
          duration = "always";
          operator = {
            type = "simple";
            operand = "process.parent.path";
            data = rexBin;
          };
        };
      };
    };
}
