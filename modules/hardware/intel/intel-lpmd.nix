{
  flake.modules.nixos.intel-lpmd = {
    services.intel-lpmd.enable = true;
    # lpmd follows the power profile over D-Bus (tuned-ppd answers it) and
    # picks one of these per profile: -1 never enters low power mode, 0 enters
    # and leaves it by load. The shipped platform configs set all three to -1.
    services.intel-lpmd.configOverrides = {
      BalancedDef = 0;
      PowersaverDef = 0;
      PerformanceDef = -1;
    };
  };
}
