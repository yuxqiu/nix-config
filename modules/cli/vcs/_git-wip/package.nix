# `git wip push|pull [HOST:DIR]` (git-wip.sh), with zsh and bash completion for
# `git wip`. `git` and `ssh` are deliberately taken from PATH, not
# runtimeInputs: run as a git subcommand, it uses the git that invoked it,
# and its own `ssh HOST` uses the same ssh as that git's pushes.
{
  writeShellApplication,
  installShellFiles,
  gh,
}:
(writeShellApplication {
  name = "git-wip";
  runtimeInputs = [ gh ];
  text = builtins.readFile ./git-wip.sh;
}).overrideAttrs
  (old: {
    nativeBuildInputs = old.nativeBuildInputs or [ ] ++ [ installShellFiles ];
    buildCommand = old.buildCommand + ''
      installShellCompletion --cmd git-wip \
        --zsh ${./completion.zsh} \
        --bash ${./completion.bash}
    '';
  })
