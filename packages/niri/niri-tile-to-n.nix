{
  fetchFromGitHub,
  writeShellApplication,
  python3,
  libnotify,
}:

let
  src = fetchFromGitHub {
    owner = "heyoeyo";
    repo = "niri_tweaks";
    rev = "d5e88e831c5fd8c955cb5bfaf7b92e486d50bfe5"; # follow:branch main
    hash = "sha256-Cw5oINxYBayrGNF9fXtgJXa75/AfFXLyNonOJYdQbj4=";
  };
in
writeShellApplication {
  name = "niri-tile-to-n";
  runtimeInputs = [
    python3
    libnotify
  ];
  text = ''
    exec python3 ${src}/niri_tilemod.py
  '';
  derivationArgs.passthru = { inherit src; };
}
