{
  flake.modules.nixos.accessibility = {
    # NixOS's defaults, written out: a desktop's mkDefault can't turn them on,
    # and a module that enables them outright fails evaluation.
    services.speechd.enable = false;
    services.orca.enable = false;
  };
}
