{
  flake.modules.homeManager.idescriptor =
    { pkgs, ... }:
    let
      # Read by Qt (QSettings) for what the user's own settings file lacks. Without
      # it, each start after a boot asks GitHub for updates and for the release
      # notes of a version it has not seen.
      defaults = pkgs.writeTextDir "iDescriptor/iDescriptor.conf" ''
        [General]
        autoCheckUpdates=false
        __APP_VERSION__=${pkgs.idescriptor.version}
      '';
    in
    {
      home.packages = [
        (pkgs.symlinkJoin {
          inherit (pkgs.idescriptor) pname version meta;
          paths = [ pkgs.idescriptor ];
          nativeBuildInputs = [ pkgs.makeWrapper ];
          postBuild = ''
            wrapProgram $out/bin/idescriptor --prefix XDG_CONFIG_DIRS : ${defaults}
            ln -sf idescriptor $out/bin/iDescriptor
          '';
        })
      ];
    };
}
