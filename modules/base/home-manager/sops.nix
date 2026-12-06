{ inputs, ... }:
{
  # Secrets are edited and re-keyed from this machine with the admin key;
  # a host that only receives its secrets through sops-nix doesn't need it.
  flake.modules.homeManager.sops-tools =
    { pkgs, ... }:
    {
      home.packages = [ inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.sops-tools ];
    };
}
