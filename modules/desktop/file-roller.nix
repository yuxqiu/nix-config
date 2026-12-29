{ inputs, ... }:
{
  flake.modules.homeManager.file-roller =
    { pkgs, ... }:
    let
      # File Roller's Flatpak packaging, read for its app ID and permissions only.
      flathubPackaging = pkgs.fetchFromGitHub {
        owner = "flathub";
        repo = "org.gnome.FileRoller";
        rev = "4899c85caa77b20d65d4a4baa968c740d5fa61d8"; # follow:branch master
        hash = "sha256-6GB2h1BpkgJcn66DP1HpGqhLf/PaVWYAmHgj1bnrHx0=";
      };
    in
    {
      programs.nix-bwrapper.apps.file-roller = {
        package = pkgs.file-roller;
        flathubManifest = "${flathubPackaging}/org.gnome.FileRoller.json";
        readOnlyHome = true;
        shareFolderOfOpenedFile = true;
        permissions = [
          "--nofilesystem=home"
          # Its dialogs are its own, not the portal's, so it extracts and creates
          # archives only in the folder of an opened one and in those granted
          # here: the ones kept across reboots.
          "--filesystem=xdg-desktop"
          "--filesystem=xdg-documents"
          "--filesystem=xdg-download"
          "--filesystem=xdg-pictures"
          "--filesystem=xdg-videos"
          # Nautilus extracts and compresses by itself (gnome-autoar).
          "--no-talk-name=org.gnome.ArchiveManager1"
        ];
        # The archive tools it runs besides libarchive and those every sandbox
        # has (tar, gzip, bzip2, xz): 7z and zip with passwords, RAR, zstd.
        bwrapper.app.addPkgs = [
          pkgs._7zz
          pkgs.unar
          pkgs.zstd
          # Confines the decoders of the image library (glycin) it draws with.
          inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.flatpak-spawn-landlock
        ];
      };
    };
}
