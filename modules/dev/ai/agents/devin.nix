{
  flake.modules.homeManager.devin =
    { pkgs, config, ... }:
    {
      persistence.directories = [ ".local/share/devin" ];
      home.packages = [ pkgs.devin-cli ];

      home.file.".config/devin/AGENTS.md".text = config.agents-md.content;
    };
}
