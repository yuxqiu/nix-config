{
  flake.modules.nixos.cedrus = {
    # About a week of logs at cedrus's measured rate (~7 MB/day, 2026-12).
    services.journald.settings.Journal.SystemMaxUse = "50M";
  };
}
