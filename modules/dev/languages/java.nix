{
  flake.modules.homeManager.java =
    { pkgs, ... }:
    {
      dev.languages.java = {
        # The JDK that projects compile and run against, and Maven for the
        # Maven projects. Editors' Java language servers bring their own
        # runtime.
        packages = with pkgs; [
          jdk
          maven
        ];
      };
    };
}
