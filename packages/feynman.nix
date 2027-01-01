# Feynman - AI research agent (literature review, paper audits, replication)
# built on the Pi coding agent.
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
  version = "0.5.95";

  src = fetchFromGitHub {
    owner = "Companion-Inc";
    repo = "feynman";
    rev = "v${version}";
    hash = "sha256-mwR0i47Y7OJpph+1h3DRHZrBNIvaIU7cvCmW+8zYwdY=";
  };

  npmDepsHash = "sha256-3WsWeRGjZ8RHdNHyPcP8QXnLOBtG5i8+EtIx2ctIZKM=";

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
