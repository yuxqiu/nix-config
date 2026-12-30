# The flake's outputs; the generated flake.nix imports this file (flake-file's
# default `outputs`).
inputs:
inputs.flake-parts.lib.mkFlake { inherit inputs; } (
  inputs.import-tree [
    ./flake
    ./modules
    ./profiles
    ./globals
  ]
)
