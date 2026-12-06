{
  flake.modules.nixos.geoclue = {
    # NixOS's default, written out: a desktop's mkDefault can't turn it on,
    # and a module that enables it outright fails evaluation.
    services.geoclue2.enable = false;
  };
}
