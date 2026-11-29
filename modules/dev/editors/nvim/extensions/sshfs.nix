{ inputs, ... }:
{
  # sshfs.nvim mounts as the user, which needs the setuid fusermount3 wrapper.
  flake.modules.nixos.sshfs = {
    programs.fuse.enable = true;
  };

  flake.modules.homeManager.nvim =
    { pkgs, ... }:
    let
      sshfs-nvim = inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.sshfs-nvim;
    in
    {
      programs.nixvim.extraPlugins = [
        sshfs-nvim
      ];

      programs.nixvim.extraPackages = [ pkgs.sshfs ];

      programs.nixvim.extraConfigLua = ''
        require("sshfs").setup({
          lead_prefix = "<leader>R",
        })
      '';
    };
}
