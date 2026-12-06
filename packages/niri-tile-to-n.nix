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
    rev = "9af823601b5cd33e70d86c7663f4337c388c010a"; # follow:branch main
    hash = "sha256-QSOKfd1ecJ9KOJa/NOww4iLUnLFo1YOx8HnxSwHJNvg=";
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
