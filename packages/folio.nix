# Folio - PDF reader and annotator (Electron), built from source and run on
# nixpkgs' Electron.
{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
  electron,
  makeWrapper,
  makeDesktopItem,
  copyDesktopItems,
}:

buildNpmPackage rec {
  pname = "folio";
  version = "1.16.1";

  src = fetchFromGitHub {
    owner = "Forward-Future";
    repo = "folio";
    rev = "v${version}";
    hash = "sha256-/i5fJrrPAg4q4ijzin7xh1R8xhgGvcNxqkgSwhdU11k=";
  };

  npmDepsHash = "sha256-QJcI7M0I1yS62jCnDcPj1XEj9++5W1qL6leQA+knJBI=";

  # nixpkgs' electron is used instead of the npm package's downloaded binary.
  env.ELECTRON_SKIP_BINARY_DOWNLOAD = "1";

  nativeBuildInputs = [
    makeWrapper
    copyDesktopItems
  ];

  # Never phone home on its own. Each automatic network request is cut at the
  # source; --replace-fail breaks the build if upstream moves these lines,
  # instead of the request silently coming back. Requests the user starts
  # (open URL, scan-language download, Ask AI) are left alone.
  postPatch = ''
    # GitHub update check (electron-updater): take the branch upstream uses
    # for distro packages, which never configures the updater. The store copy
    # can't update itself anyway.
    substituteInPlace electron/main.cjs \
      --replace-fail 'if (kind === "package") {' 'if (true) {'

    # Chromium spellcheck dictionaries: on Linux, Electron 45 downloads
    # Hunspell dictionaries for the locale from redirector.gvt1.com as soon as
    # a session is created, whatever the window's `spellcheck` setting or
    # setSpellCheckerEnabled(false). An empty language list, set as each
    # session is created, stops it (traced with strace under xvfb: no
    # connections from the default session or extra partitions). Folio loses
    # spelling suggestions in its text fields.
    substituteInPlace electron/main.cjs \
      --replace-fail \
        'const { autoUpdater } = require("electron-updater");' \
        'const { autoUpdater } = require("electron-updater");
    app.on("session-created", (s) => s.setSpellCheckerLanguages([]));'
  '';

  # `npm run build` type-checks and bundles the renderer into dist/; its
  # prebuild step copies pdf.js and Tesseract assets out of node_modules.
  npmBuildScript = "build";

  installPhase = ''
    runHook preInstall

    npm prune --omit=dev --no-audit --no-fund
    app=$out/share/folio/app
    mkdir -p $app
    cp -r dist electron node_modules package.json $app/
    install -Dm644 build/icon.png $out/share/icons/hicolor/512x512/apps/folio.png

    # ELECTRON_FORCE_IS_PACKAGED makes app.isPackaged true, as in upstream's
    # release builds: the FOLIO_TEST_* / FOLIO_DEV_URL environment hooks stay
    # off and the updater takes the distro-package branch patched above.
    makeWrapper ${lib.getExe electron} $out/bin/folio \
      --add-flags $app \
      --add-flags "\''${NIXOS_OZONE_WL:+\''${WAYLAND_DISPLAY:+--ozone-platform-hint=auto --enable-features=WaylandWindowDecorations --enable-wayland-ime=true}}" \
      --set ELECTRON_FORCE_IS_PACKAGED 1 \
      --inherit-argv0

    runHook postInstall
  '';

  desktopItems = [
    (makeDesktopItem {
      # Upstream's desktopName; Electron sets the Wayland app id from it.
      name = "folio-pdf-reader";
      desktopName = "Folio";
      comment = meta.description;
      exec = "folio %U";
      icon = "folio";
      categories = [ "Office" ];
      mimeTypes = [
        "application/pdf"
        "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
        "application/msword"
      ];
      startupWMClass = "Folio";
    })
  ];

  meta = {
    description = "PDF reader and editor: highlight, annotate, sign, and ask AI about documents";
    homepage = "https://github.com/Forward-Future/folio";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "folio";
  };
}
