{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
  fetchNpmDeps,
}:

buildNpmPackage rec {
  pname = "paseo-plugin-better-paseo";
  version = "1.12.0";

  src = fetchFromGitHub {
    owner = "RoundRedDot";
    repo = "better-paseo";
    rev = version;
    hash = "sha256-z43YwbvHqxxGL6NzYcHP5J6nDkm8ib0McAZr1fDL7xE=";
  };

  # Not `npmDepsHash`: nix-update-git can't compute that one next to a
  # `postPatch`, and would skip the package. This way it updates `version` and
  # `src.hash`; then set this hash to "" and build, and nix prints it.
  npmDeps = fetchNpmDeps {
    name = "${pname}-${version}-npm-deps";
    inherit src;
    hash = "sha256-zWMcCbBGvo7JujGxkZVfVHmQL2wxpeC1rP71c7iOha4=";
  };

  # The manifest's own build step: `npm ci --omit=dev --ignore-scripts`, then
  # `build-client.mjs --install`.
  npmFlags = [
    "--omit=dev"
    "--ignore-scripts"
  ];

  postPatch = ''
    # The script bundles the highlighter and removes what is not read at
    # runtime only in Paseo's own install directory.
    substituteInPlace scripts/build-client.mjs \
      --replace-fail "const staging = isStagingRoot(ROOT);" "const staging = true;"

    # Turn off the daily checks for new versions of itself and of the agents.
    # The plugin's settings can turn them on.
    substituteInPlace shared/preferences-settings.ts \
      --replace-fail "autoUpdateCheck: flag(true)" "autoUpdateCheck: flag(false)"
    substituteInPlace client/preferences.ts \
      --replace-fail "autoUpdateCheck: true," "autoUpdateCheck: false,"
  '';

  buildPhase = ''
    runHook preBuild
    node scripts/build-client.mjs --install
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    cp -r . $out
    runHook postInstall
  '';

  meta = {
    description = "Paseo plugin: a board of every agent and a clearer chat timeline";
    homepage = "https://github.com/RoundRedDot/better-paseo";
    license = lib.licenses.mit;
  };
}
