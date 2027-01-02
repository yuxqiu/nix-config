{
  lib,
  stdenvNoCC,
  fetchFromGitHub,
}:

stdenvNoCC.mkDerivation rec {
  pname = "paseo-plugin-genui";
  version = "0.4.1";

  src = fetchFromGitHub {
    owner = "anh-chu";
    repo = "paseo-plugin-genui";
    rev = "v${version}";
    hash = "sha256-mVOKfqJqTryuZ42ui8duXqx2ZpvY+9SFIqosJwBOiIQ=";
  };

  # Paseo compiles the plugin's source itself.
  installPhase = ''
    runHook preInstall
    cp -r . $out
    runHook postInstall
  '';

  meta = {
    description = "Paseo plugin: charts, diagrams and forms drawn in agents' replies";
    homepage = "https://github.com/anh-chu/paseo-plugin-genui";
    license = lib.licenses.asl20;
  };
}
