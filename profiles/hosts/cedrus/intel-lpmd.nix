{
  flake.modules.nixos.cedrus = {
    # lpmd follows the power profile over D-Bus (tuned-ppd answers it) and
    # picks one of these per profile: -1 never enters low power mode, 0 enters
    # and leaves it by load. The shipped config for cedrus's CPU (family 6
    # model 204, intel_lpmd_config_F6_M204.xml) sets all three to -1.
    services.intel-lpmd.configOverrides = {
      BalancedDef = 0;
      PowersaverDef = 0;
      PerformanceDef = -1;
    };
  };
}
