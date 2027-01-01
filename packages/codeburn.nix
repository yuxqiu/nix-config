# CodeBurn - See where your AI coding tokens go
# Built from GitHub source using buildNpmPackage + tsup.
# Recipe adapted from https://github.com/selfhost-it/codeburn-nix
#
# nix-update-git (its build-npm-package rule) updates `version` and the
# source hash, not the three npm dependency hashes: after an update, set
# `npmDeps.hash`, `dashDeps.hash` and `recapDeps.hash` to "" and build, and
# nix prints each correct hash.
{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
  fetchNpmDeps,
  nodejs_22,
}:

buildNpmPackage rec {
  pname = "codeburn";
  version = "0.10.1";

  src = fetchFromGitHub {
    owner = "getagentseal";
    repo = "codeburn";
    rev = "v${version}";
    hash = "sha256-1/AWfMY9MFU2exBpcWOrfylrpsLSelUz3A2LLsQcCkM=";
  };

  nodejs = nodejs_22;

  # The React web dashboard (`dash/`) and the recap page (`recap/`) are
  # separate npm packages with their own lockfiles, and the root `build`
  # script runs `cd <dir> && npm ci ... && npm run build` for each. Those
  # nested installs cannot reach the network in the sandbox, so their
  # dependencies are vendored here as fixed-output derivations and
  # provisioned in `preBuild` instead.
  dashDeps = fetchNpmDeps {
    name = "${pname}-${version}-dash-npm-deps";
    src = "${src}/dash";
    hash = "sha256-X3gCMw4bxHpfv5zNmZmWAcpiiTViBWjd8OFUHRNbnPY=";
  };

  recapDeps = fetchNpmDeps {
    name = "${pname}-${version}-recap-npm-deps";
    src = "${src}/recap";
    hash = "sha256-bNzWkPIfHK5aY1i/k1OiKFKb6DkRNOOR9Bw903SI1Ac=";
  };

  # Not `npmDepsHash`: nix-update-git can't compute that one next to a
  # `postPatch`, and would skip the package. This way it updates `version` and
  # `src.hash`; then set this hash to "" and build, and nix prints it.
  npmDeps = fetchNpmDeps {
    name = "${pname}-${version}-npm-deps";
    inherit src;
    hash = "sha256-bbpqMiBeI2GbilBJA7E31AKuW8gpXpgS7O++/eO2QSY=";
  };

  postPatch = ''
    # dash/ and recap/ node_modules are provisioned offline in preBuild —
    # drop the in-script `npm ci`, which would otherwise fail against the
    # root-only npm cache set up by npmConfigHook.
    substituteInPlace package.json \
      --replace-fail \
        "cd dash && npm ci --no-audit --no-fund --silent && npm run build" \
        "cd dash && npm run build" \
      --replace-fail \
        "cd recap && npm ci --no-audit --no-fund --silent && npm run build" \
        "cd recap && npm run build"

    # Never phone home on its own. Each automatic network call is cut at the
    # source; --replace-fail breaks the build if upstream moves these lines,
    # instead of the fetch silently coming back. Explicit network commands
    # (quota, sync, update, plugin install, menubar, import --sync, LAN
    # share/devices discovery) are left alone.
    #   - LiteLLM prices: price from the bundled snapshot only
    #     (upstream's test-only CODEBURN_PRICING_SNAPSHOT_ONLY escape hatch).
    substituteInPlace src/models.ts \
      --replace-fail "process.env['CODEBURN_PRICING_SNAPSHOT_ONLY']" "true"
    #   - Frankfurter FX rates: use a cached rate or fall back to USD.
    substituteInPlace src/currency.ts \
      --replace-fail "process.env['CODEBURN_FX_NO_FETCH']" "true"
    #   - cursor.com usage export (same as CODEBURN_CURSOR_SYNC=0).
    substituteInPlace src/cursor-sync.ts \
      --replace-fail \
        "if (process.env['CODEBURN_CURSOR_SYNC'] === '0') return false" \
        "return false"
    #   - Vercel AI Gateway report, fetched whenever AI_GATEWAY_API_KEY is set.
    substituteInPlace src/providers/vercel-gateway.ts \
      --replace-fail "if (!key) return []" "if (true) return []"
  '';

  # Install the dashboard's and the recap page's dependencies from the
  # vendored caches. Each cache is copied out of the store because npm needs
  # write access to it, and npmConfigHook has already exported
  # npm_config_offline=true for us.
  preBuild = ''
    cp -r ${dashDeps} "$TMPDIR/dash-npm-cache"
    chmod -R u+w "$TMPDIR/dash-npm-cache"
    npm_config_cache="$TMPDIR/dash-npm-cache" \
      npm ci --prefix dash --ignore-scripts --no-audit --no-fund

    cp -r ${recapDeps} "$TMPDIR/recap-npm-cache"
    chmod -R u+w "$TMPDIR/recap-npm-cache"
    npm_config_cache="$TMPDIR/recap-npm-cache" \
      npm ci --prefix recap --ignore-scripts --no-audit --no-fund
  '';

  meta = with lib; {
    description = "See where your AI coding tokens go - by task, tool, model, and project";
    homepage = "https://github.com/getagentseal/codeburn";
    license = licenses.mit;
    platforms = platforms.all;
    mainProgram = "codeburn";
  };
}
