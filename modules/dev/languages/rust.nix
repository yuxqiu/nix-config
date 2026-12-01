{
  flake.modules.homeManager.rust =
    { pkgs, ... }:
    {
      # Installed toolchains and the default-toolchain setting. Without them
      # the rustup proxies (rust-analyzer, cargo, rustc) refuse to run.
      persistence.directories = [ ".rustup" ];

      dev.languages.rust = {
        # rustup provides cargo, rustc, rust-analyzer, rustfmt and clippy,
        # following each project's rust-toolchain pin.
        packages = [ pkgs.rustup ];
      };
    };
}
