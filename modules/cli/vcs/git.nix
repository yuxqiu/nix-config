{
  flake.modules.homeManager.git =
    {
      config,
      pkgs,
      ...
    }:
    let
      git-wip = pkgs.callPackage ./_git-wip/package.nix { };
    in
    {
      programs.git = {
        enable = true;

        settings = {
          user = {
            inherit (config.identity) name email;
          };

          init.defaultBranch = "main";

          branch.sort = "-committerdate";
          tag.sort = "version:refname";

          commit.verbose = true;
          help.autocorrect = "prompt";

          alias = {
            graph = "log --all --graph --decorate --oneline";
            rank = "shortlog -s -n --no-merges";
            info = "!onefetch";
            uncommit = ''
              !f() {
                if git rev-parse --verify HEAD^ >/dev/null 2>&1; then
                  git reset --soft HEAD^;
                else
                  git update-ref -d HEAD;
                fi;
              }; f
            '';
          };

          diff = {
            algorithm = "histogram";
            colorMoved = false;
            mnemonicPrefix = true;
            renames = true;
          };

          fetch = {
            prune = true;
            pruneTags = true;
            all = true;
          };

          pull = {
            rebase = true;
          };

          push = {
            autoSetupRemote = true;
            followTags = true;
          };

          rebase = {
            autoStash = true;
          };
        };

        lfs.enable = true;

        signing = {
          key = config.identity.keys."github-sign";
          format = "ssh";
          signByDefault = true;
        };

        ignores = [
          "**/.DS_Store"
          "**/.idea"
          "**/target/"
          "**/__pycache__/"
          "**/.pytest_cache"
          "**/.dev"
          "**/.logs"
          # Where agents put a project's worktrees (modules/dev/ai/agents/agents-md.nix).
          "**/.worktrees/"
        ];
      };

      programs.zsh.shellAliases = {
        guc = "git uncommit";
      };

      programs.delta = {
        enable = true;
        enableGitIntegration = true;
      };

      home.packages = with pkgs; [
        git-wip
        git-absorb
        git-cliff
        git-crypt
        git-fame
        mergiraf
        onefetch
      ];
    };
}
