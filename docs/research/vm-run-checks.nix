# Disposable native microvm.nix/QEMU fixtures, isolated from kept owner data.
let
  flake = builtins.getFlake (toString ../..);
  inherit (flake.nixosConfigurations.cedrus) pkgs;
  inherit (pkgs) lib;
  base = ../../modules/virtualization/vm-run;
  homes = lib.attrValues flake.nixosConfigurations.cedrus.config.home-manager.users;
  home = lib.findFirst (h: h ? programs.vm-run.guests.agent) (throw "missing vm-run home") homes;
  production = lib.findFirst (
    p: (p.name or "") == "vm-run"
  ) (throw "missing vm-run package") home.home.packages;
  definition = import (base + "/_guest.nix") {
    inherit (flake) inputs;
    inherit pkgs;
  };
  fixture =
    label: name: moduleText:
    let
      extra = pkgs.writeText "vm-run-${label}-fixture.nix" moduleText;
      system = home.programs.vm-run.guests.${name}.extendModules { modules = [ "${extra}" ]; };
      c = system.config;
      m = c.microvm;
      expression = pkgs.writeText "vm-run-${label}-fixture-runner.nix" ''
        { cpus, mem, cid }:
        let
          flake = builtins.getFlake ${lib.strings.escapeNixString flake.outPath};
          original = flake.nixosConfigurations.cedrus.config.home-manager.users.${lib.strings.escapeNixString home.home.username}.programs.vm-run.guests.${lib.strings.escapeNixString name}.extendModules { modules = [ ${extra} ]; };
          resized = original.extendModules {
            modules = [ ({ lib, ... }: {
              microvm.vcpu = lib.mkForce cpus;
              microvm.mem = lib.mkForce mem;
              microvm.vsock.cid = lib.mkForce cid;
            }) ];
          };
        in
          assert resized.config.system.build.toplevel == original.config.system.build.toplevel;
          resized.config.microvm.declaredRunner
      '';
    in
    pkgs.callPackage (base + "/_launcher.nix") {
      inherit (production) sources;
      inherit (definition) guest;
      templates.${label} = {
        inherit (m) mem vcpu;
        inherit (c.vm-run) storage;
        seeds = map lib.getExe c.vm-run.seeds;
        runner = m.declaredRunner;
        inherit expression;
      };
    };
  workflow =
    internet:
    lib.genAttrs [ "agent" "forge" ] (
      name:
      fixture name name ''
        { lib, ... }: {
          vm-run.internet = lib.mkForce ${lib.boolToString internet};
          vm-run.storage = lib.mkForce "storage-probe";
        }
      ''
    );
in
assert pkgs.stdenv.hostPlatform.system == builtins.currentSystem;
rec {
  offline = fixture "offline" "offline" ''
    { pkgs, ... }: { environment.systemPackages = [ pkgs.acl ]; }
  '';
  isolation = fixture "qemu" "untrusted" ''
    { pkgs, ... }: { environment.systemPackages = [ pkgs.python3 pkgs.bind.dnsutils pkgs.iperf3 ]; }
  '';
  storage = workflow false;
  workflows = workflow true;
  proof = pkgs.writeText "vm-run-proof.json" (
    builtins.toJSON {
      inherit (offline)
        configuration
        source
        python
        namespaces
        ;
      package = "${offline}";
      fixtures = lib.mapAttrs (_: p: "${p}") {
        inherit isolation;
        inherit (workflows) agent forge;
      };
    }
  );
  networkTools = pkgs.buildEnv {
    name = "vm-run-network-check-tools";
    paths = with pkgs; [
      nftables
      util-linux
      procps
      passt
      iperf3
      sysstat
      iproute2
      python3
      bind.dnsutils
      dnsmasq
    ];
    pathsToLink = [ "/bin" ];
  };
}
