# Feynman - AI research agent (literature review, paper audits, replication)
# built on the Pi coding agent.
#
# nix-update-git updates `version` and the source hash, not `npmDepsHash`:
# after an update, set it to "" and build, and nix prints the correct hash.
{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
  fd,
  makeWrapper,
  ripgrep,
}:

buildNpmPackage rec {
  pname = "feynman";
  version = "0.5.92";

  src = fetchFromGitHub {
    owner = "Companion-Inc";
    repo = "feynman";
    rev = "v${version}";
    hash = "sha256-KVuNEBCwkLXP3OKrIv26Nzz9hCE4KmXe+NNts+lZ53E=";
  };

  npmDepsHash = "sha256-JvTqN1/XY5K21d06Ehfuo0V43itJPwbTTJGF0AwBWEE=";

  nativeBuildInputs = [ makeWrapper ];

  # - FEYNMAN_TELEMETRY: PostHog usage events and error reports, on by default.
  # - PI_OFFLINE: Pi's automatic requests to pi.dev (model catalogs, version
  #   check) and its downloads of fd and ripgrep, which come from nixpkgs
  #   here. It also blocks Pi's package installs, so it is only a default:
  #   `PI_OFFLINE= feynman packages install <preset>`.
  postInstall = ''
    wrapProgram "$out/bin/feynman" \
      --set FEYNMAN_TELEMETRY off \
      --set-default PI_OFFLINE 1 \
      --suffix PATH : ${
        lib.makeBinPath [
          fd
          ripgrep
        ]
      }
  '';

  meta = {
    description = "Open source AI research agent";
    homepage = "https://github.com/Companion-Inc/feynman";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    mainProgram = "feynman";
  };
}
