{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
}:

let
  src = fetchFromGitHub {
    owner = "a31521424";
    repo = "paseo-kit";
    rev = "7952b362ff93fb2af53bb346529b5ad1d432b724"; # follow:branch main
    hash = "sha256-5S1se1YRs4au+tMvrVsOg77jTpVqWr/4hmkgqgN8rjw=";
  };
in
stdenvNoCC.mkDerivation {
  pname = "paseo-plugin-host-monitor";
  version = "unstable-2026-12-28";

  inherit src;

  # Paseo compiles the plugin's source itself.
  installPhase = ''
    runHook preInstall
    cp -r plugins/host-monitor $out
    runHook postInstall
  '';

  meta = {
    description = "Paseo plugin: CPU, memory, disk and network use of the daemon's host";
    homepage = "https://github.com/a31521424/paseo-kit";
    license = lib.licenses.asl20;
  };
}
