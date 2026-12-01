{
  flake.modules.homeManager.lean =
    { pkgs, ... }:
    {
      # Installed toolchains (~3 GiB each) and the default-toolchain setting,
      # so they are not held in the tmpfs root and refetched after reboot.
      persistence.directories = [ ".elan" ];

      dev.languages.lean = {
        # elan installs each project's pinned lean/lake toolchain.
        packages = [ pkgs.elan ];
      };
    };
}
