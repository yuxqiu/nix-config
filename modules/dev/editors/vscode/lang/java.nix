{
  flake.modules.homeManager.vscode =
    {
      pkgs,
      config,
      lib,
      ...
    }:
    lib.mkIf (config.dev.languages ? java) {
      programs.vscode.profiles.default = {
        extensions = with pkgs.vscode-marketplace; [
          redhat.java
          vscjava.vscode-java-debug
          vscjava.vscode-java-test
          vscjava.vscode-maven
        ];

        userSettings."[java]" = {
          "editor.defaultFormatter" = "redhat.java";
        };
      };
    };
}
