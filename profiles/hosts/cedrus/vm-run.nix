{
  flake.modules.homeManager.cedrus.programs.vm-run = {
    backend = "qemu";
    # One of QEMU's named models, so guests see the vendor (which KVM passes
    # through anyway) and a name every guest of that model shares, not this
    # host's CPU. Old enough that current Intel CPUs have all its features,
    # and it includes the extensions binaries commonly require (AES-NI,
    # PCLMULQDQ).
    guest.microvm.cpu = "Skylake-Client-v4";
  };
}
