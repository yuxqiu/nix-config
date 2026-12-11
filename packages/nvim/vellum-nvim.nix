{
  lib,
  vimUtils,
  buildNpmPackage,
  fetchFromGitHub,
  nodejs,
  chrome-headless-shell,
}:

vimUtils.buildVimPlugin rec {
  pname = "vellum.nvim";
  version = "0.5.0";

  src = fetchFromGitHub {
    owner = "blackhat-7";
    repo = "vellum.nvim";
    rev = "v${version}";
    hash = "sha256-LKFHxe+n/Rugg5hTsRjKtu+f8Yr9cPOPgLoOcin+HBk=";
  };

  # What the upstream build.lua does with `npm ci`.
  passthru.render = buildNpmPackage {
    pname = "vellum-render";
    inherit version;
    src = "${src}/render";
    npmDepsHash = "sha256-E7Sx+xAcIJ+rkSoNx86wzGrMW58qBprnRhrTq6KFA+0=";
    dontNpmBuild = true;
    env.PUPPETEER_SKIP_DOWNLOAD = "1";
    installPhase = ''
      mkdir -p $out
      cp -r node_modules $out/
    '';
  };

  # Use nixpkgs node and headless Chromium instead of PATH and puppeteer's
  # download. With chrome-headless-shell, the only network traffic left is
  # remote markdown images.
  postPatch = ''
    substituteInPlace lua/vellum/browser.lua lua/vellum/health.lua \
      --replace-fail "'node'" "'${lib.getExe nodejs}'"
    substituteInPlace render/browser.mjs \
      --replace-fail "headless: 'shell'," "headless: 'shell', executablePath: '${lib.getExe chrome-headless-shell}',"
  '';

  postInstall = ''
    ln -s ${passthru.render}/node_modules $out/render/node_modules
  '';

  # test/ and build.lua require a dev setup
  doCheck = false;

  meta = {
    description = "Live GitHub-markdown preview beside your buffer, with mermaid diagrams as images";
    homepage = "https://github.com/blackhat-7/vellum.nvim";
    license = lib.licenses.mit;
  };
}
