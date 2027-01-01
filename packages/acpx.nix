# acpx - headless command-line client for the Agent Client Protocol, with
# which one coding agent (or a script) runs another.
{
  lib,
  stdenv,
  fetchFromGitHub,
  fetchPnpmDeps,
  makeWrapper,
  nodejs,
  pnpm_11,
  pnpmConfigHook,
}:

stdenv.mkDerivation rec {
  pname = "acpx";
  version = "0.28.0";

  src = fetchFromGitHub {
    owner = "openclaw";
    repo = "acpx";
    rev = "v${version}";
    hash = "sha256-CNdyEIEKTA3vExSHx9YJ0wHGI/YRM5ZNC3VzHLZIMjg=";
  };

  # nix-update-git updates `version` and `src.hash`; then set this hash to ""
  # and build, and nix prints it.
  pnpmDeps = fetchPnpmDeps {
    # fetchPnpmDeps takes no `name`; this gives acpx-<version>-pnpm-deps. The
    # version makes a hash left from the previous version fail, instead of
    # reusing that version's dependencies.
    pname = "${pname}-${version}";
    inherit src;
    pnpm = pnpm_11;
    fetcherVersion = 5;
    hash = "sha256-/BMsFmG2Rg6VPxkQ/wn6o1uP5lniBSDK9uOlGPP2jaY=";
  };

  nativeBuildInputs = [
    makeWrapper
    nodejs
    pnpm_11
    pnpmConfigHook
  ];

  buildPhase = ''
    runHook preBuild
    pnpm run build
    # Reinstall only the runtime dependencies.
    rm -r node_modules
    pnpm install --offline --prod --ignore-scripts --frozen-lockfile
    # pnpm's state files contain timestamps.
    rm node_modules/.modules.yaml node_modules/.pnpm-workspace-state-v1.json
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/lib/acpx"
    cp -r dist node_modules package.json skills "$out/lib/acpx"
    makeWrapper ${lib.getExe nodejs} "$out/bin/acpx" \
      --add-flags "$out/lib/acpx/dist/cli.js"
    runHook postInstall
  '';

  meta = {
    description = "Headless CLI client for the Agent Client Protocol";
    homepage = "https://github.com/openclaw/acpx";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "acpx";
  };
}
