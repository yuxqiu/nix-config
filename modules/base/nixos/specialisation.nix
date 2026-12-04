{
  flake.modules.nixos.base =
    { lib, ... }:
    {
      # Every specialisation writes its name to /etc/specialisation. nh reads
      # that file to stay in the running specialisation across `nh os switch`
      # and `nh os rollback` (nh docs/README.md, "Specialisations support"),
      # and `os-spec` reads it to show which one is active.
      options.specialisation = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule (
            { name, ... }:
            {
              configuration.environment.etc.specialisation.text = name;
            }
          )
        );
      };
    };
}
