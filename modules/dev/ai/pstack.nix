{ inputs, ... }:
{
  flake.modules.homeManager.pstack =
    { pkgs, ... }:
    let
      pstack = inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.pstack;
    in
    {
      # The skills' scripts run under bun from PATH: watch-pr and ship-pr
      # (`#!/usr/bin/env bun`) and statechart (`exec bun`).
      home.packages = [ pkgs.bun ];
      programs.claude-code.plugins.pstack = "${pstack}/plugin";

      skills.sources.pstack = "${pstack}/skills";
    };
}
