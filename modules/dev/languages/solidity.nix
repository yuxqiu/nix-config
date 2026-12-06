{
  flake.modules.homeManager.solidity = {
    # No local toolchain: editors' Solidity extensions fetch the compiler
    # version each project asks for.
    dev.languages.solidity = { };
  };
}
