{
  flake.modules.homeManager.ssh-copy-id =
    { pkgs, config, ... }:
    {
      home.packages = [
        (
          (pkgs.writeShellApplication {
            name = "ssh-copy-id-general";
            runtimeInputs = with pkgs; [
              coreutils
              openssh
            ];
            text = ''
              tmp_key="$(mktemp --suffix=.pub)"
              trap 'rm -f "$tmp_key"' EXIT
              printf '%s\n' '${config.identity.keys."general-ssh"}' > "$tmp_key"
              exec ssh-copy-id -f -i "$tmp_key" "$@"
            '';
          }).overrideAttrs
            (old: {
              # It completes as ssh-copy-id, whose arguments it passes on.
              nativeBuildInputs = old.nativeBuildInputs or [ ] ++ [ pkgs.installShellFiles ];
              buildCommand = old.buildCommand + ''
                installShellCompletion --cmd ssh-copy-id-general \
                  --zsh ${./ssh-copy-id-general-completion.zsh} \
                  --bash ${./ssh-copy-id-general-completion.bash}
              '';
            })
        )
      ];
    };
}
