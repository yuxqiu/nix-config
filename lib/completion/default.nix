# Adds zsh and bash completion to a tool that answers `<tool> __complete
# WORD...` (completion.zsh and completion.bash, bound to the tool's name).
{ installShellFiles, writeText }:
tool:
let
  name = tool.meta.mainProgram;
in
tool.overrideAttrs (old: {
  nativeBuildInputs = old.nativeBuildInputs or [ ] ++ [ installShellFiles ];
  buildCommand = old.buildCommand + ''
    installShellCompletion --cmd ${name} \
      --zsh ${writeText "_${name}" ("#compdef ${name}\n" + builtins.readFile ./completion.zsh)} \
      --bash ${
        writeText "${name}.bash" (
          builtins.readFile ./completion.bash + "complete -F _complete_with_tool ${name}\n"
        )
      }
  '';
})
