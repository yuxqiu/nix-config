# Playwright's chrome-headless-shell, as bin/chrome-headless-shell. Used
# instead of the full `chromium`, which phones home (GCM, component updater,
# account checks, DoH probes) even with --disable-background-networking; the
# shell has none of those services. It is always headless.
{
  lib,
  stdenv,
  runCommandLocal,
  playwright-driver,
}:
let
  # The directory in playwright-driver's chromium-headless-shell output on
  # each Linux system nixpkgs builds it for.
  directories = {
    x86_64-linux = "chrome-headless-shell-linux64";
    aarch64-linux = "chrome-headless-shell-linux-arm64";
  };
  directory =
    directories.${stdenv.hostPlatform.system}
      or (throw "chrome-headless-shell: unsupported system ${stdenv.hostPlatform.system}");
in
runCommandLocal "chrome-headless-shell"
  {
    meta = {
      description = "Chromium's headless shell, as packaged for Playwright";
      mainProgram = "chrome-headless-shell";
      platforms = lib.attrNames directories;
    };
  }
  ''
    mkdir -p "$out/bin"
    ln -s ${playwright-driver.components.chromium-headless-shell}/${directory}/chrome-headless-shell "$out/bin/chrome-headless-shell"
  ''
