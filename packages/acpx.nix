# acpx - headless command-line client for the Agent Client Protocol, with
# which one coding agent (or a script) runs another.
#
# nix-update-git updates `version` and the source hash, not `pnpmDeps.hash`:
# after an update, set it to "" and build, and nix prints the correct hash.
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
  version = "0.27.4";

  src = fetchFromGitHub {
    owner = "openclaw";
    repo = "acpx";
    rev = "v${version}";
    hash = "sha256-CF3LZeb9HXYkEfShsJTwVnAMoEUD27UMzpyZzHtO5Bs=";
  };

  pnpmDeps = fetchPnpmDeps {
    inherit pname version src;
    pnpm = pnpm_11;
    fetcherVersion = 5;
    hash = "sha256-gADYLMskdEZKsfYCLhv2xoIGy9veHpePj+Gi7z3eDyI=";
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
