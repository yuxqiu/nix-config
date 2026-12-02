# tongs - terminal code review inbox for GitHub and GitLab.
# Its only automatic network requests go to the forges of the scanned repos;
# the desktop installer (`tongs desktop ...`) runs only when asked for.
{
  lib,
  python3Packages,
  fetchFromGitHub,
}:

python3Packages.buildPythonApplication rec {
  pname = "tongs";
  version = "1.1.2";
  pyproject = true;

  src = fetchFromGitHub {
    owner = "andre-motta";
    repo = "tongs";
    rev = "v${version}";
    hash = "sha256-OqctMTF3cesmY88T8vNJRwk1VO8cKhTih7CcWyIGEZ8=";
  };

  # hatch-vcs reads the version from git, which the fetched source lacks.
  env.SETUPTOOLS_SCM_PRETEND_VERSION = version;

  build-system = with python3Packages; [
    hatchling
    hatch-vcs
  ];

  dependencies = with python3Packages; [
    textual
    httpx
    platformdirs
    pyperclip
    aiosqlite
    packaging
    sigstore
  ];

  pythonImportsCheck = [
    "tongs"
    "tongs.app"
  ];

  meta = {
    description = "Terminal code review inbox for GitHub and GitLab";
    homepage = "https://github.com/andre-motta/tongs";
    license = lib.licenses.mit;
    mainProgram = "tongs";
  };
}
