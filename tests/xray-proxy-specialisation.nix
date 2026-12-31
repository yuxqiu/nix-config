# VM test for cedrus's `proxy` specialisation (profiles/hosts/cedrus/xray.nix)
# with the real dns and specialisation modules, entered and left with os-spec
# and kept across os-switch:
# - in `proxy`, Xray adds the TUN routes and points resolved at itself; names
#   resolve to fake IPs and a site is reached by name through the TUN;
#   `os-spec base` undoes all of it.
# - in `proxy`, only Xray reaches a public address over the physical link: not
#   when Xray is stopped, nor past a more specific route or from a socket bound
#   to the link. LAN hosts stay reachable, their DNS does not.
# - os-switch while in `proxy` moves to the next generation, stays in `proxy`,
#   and leaves the base entry as the boot default, so a reboot comes back
#   without the proxy. A plain `nh os switch` in `proxy` makes the proxy entry
#   the boot default, which is why os-switch does not use it there.
{
  pkgs,
  nixosXray,
  nixosDns,
  nixosSpecialisation,
  os-spec,
  os-switch,
}:
let
  serverIp = "192.168.1.2";
  # The server's address outside every LAN range (TEST-NET-3, RFC 5737).
  publicIp = "203.0.113.1";

  # Stands in for the sops `xray.json`, in the shape xray.nix requires, with a
  # direct (freedom) outbound instead of a proxy server. The second DNS
  # server answers web.test for freedom's own lookups, which skip FakeDNS.
  xrayJson = pkgs.writeText "xray.json" (
    builtins.toJSON {
      # Info logs the domain sniffing recovers from a fake IP.
      log.loglevel = "info";
      dns.servers = [
        "fakedns"
        serverIp
      ];
      routing.rules = [
        {
          type = "field";
          inboundTag = [ "tun" ];
          port = 53;
          outboundTag = "dns-out";
        }
      ];
      outbounds = [
        {
          tag = "direct";
          protocol = "freedom";
          settings.domainStrategy = "UseIPv4";
        }
      ];
    }
  );
in
pkgs.testers.runNixOSTest {
  name = "xray-proxy-specialisation";
  globalTimeout = 1200;

  nodes.machine =
    {
      lib,
      pkgs,
      extendModules,
      ...
    }:
    let
      # The generation os-switch moves to: this one plus a marker. Built on the
      # host and copied into the VM, so nh only finds it in the store.
      nextGeneration =
        (extendModules {
          modules = [
            {
              environment.etc.generation.text = "next";
              virtualisation.additionalPaths = lib.mkForce [ ];
            }
          ];
        }).config.system.build.toplevel;
    in
    {
      imports = [
        nixosSpecialisation
        nixosDns
        nixosXray
      ];

      # What xray.nix reads from sops-nix; the test writes the file itself.
      options.sops.secrets = lib.mkOption {
        type = lib.types.attrsOf (
          lib.types.submodule (
            { name, ... }:
            {
              options.restartUnits = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
              };
              options.path = lib.mkOption {
                type = lib.types.str;
                default = "/run/secrets/${name}";
              };
            }
          )
        );
        default = { };
      };

      config = {
        environment.etc.generation.text = lib.mkDefault "first";
        system.build.nextGeneration = nextGeneration;
        virtualisation.additionalPaths = [ nextGeneration ];

        # Boot entries are what os-switch is checked against.
        virtualisation.useBootLoader = true;
        virtualisation.useEFIBoot = true;
        boot.loader.systemd-boot.enable = true;
        boot.loader.efi.canTouchEfiVariables = true;
        system.switch.enable = true;
        # Kept across the reboot (a zero ID stops dbus-broker).
        environment.etc.machine-id.text = "1234567890abcdef1234567890abcdef\n";

        nix.enable = true;
        nix.settings = {
          experimental-features = [
            "nix-command"
            "flakes"
          ];
          substituters = lib.mkForce [ ];
        };
        virtualisation.memorySize = 2048;

        # nh refuses to run as root; it and os-spec elevate with sudo.
        users.users.alice = {
          isNormalUser = true;
          extraGroups = [ "wheel" ];
        };
        security.sudo.wheelNeedsPassword = false;

        networking.networkmanager.enable = true;
        networking.networkmanager.unmanaged = [
          "eth0"
          "eth1"
        ];
        # The server is the uplink, so autoOutboundsInterface picks eth1.
        networking.defaultGateway = serverIp;

        environment.systemPackages = [
          os-spec
          os-switch
          # os-switch ends with `hm-news --notify` from Home Manager.
          (pkgs.writeShellScriptBin "hm-news" "true")
          pkgs.nh
          pkgs.curl
          pkgs.dig
          pkgs.nftables
        ];
      };
    };

  nodes.server = {
    networking.interfaces.lo.ipv4.addresses = [
      {
        address = publicIp;
        prefixLength = 32;
      }
    ];
    networking.firewall.allowedTCPPorts = [
      53
      80
    ];
    networking.firewall.allowedUDPPorts = [ 53 ];
    services.dnsmasq = {
      enable = true;
      resolveLocalQueries = false;
      settings.address = "/web.test/${publicIp}";
    };
    services.nginx = {
      enable = true;
      virtualHosts."web.test".locations."/".return = "200 hello-from-web";
    };
  };

  testScript =
    { nodes, ... }:
    let
      # A flake whose `machine` configuration is the prebuilt next generation.
      # Reading a store path needs --impure, which os-switch passes on to nh.
      flake = pkgs.writeText "flake.nix" ''
        {
          outputs = _: {
            nixosConfigurations.machine.config.system.build.toplevel =
              builtins.storePath "${nodes.machine.system.build.nextGeneration}";
          };
        }
      '';
    in
    ''
      import re

      def as_alice(cmd):
          return machine.succeed(f"su - alice -c 'cd ~/flake && {cmd}' 2>&1")

      # Title of the default boot entry, e.g. "NixOS (proxy) (Generation 2 ...)".
      def boot_default():
          entry = machine.succeed("grep '^default ' /boot/loader/loader.conf").split()[1]
          return machine.succeed(f"grep '^title ' /boot/loader/entries/{entry}").removeprefix("title ").strip()

      def write_secret():
          # The VM boots from a disk image, not the host's store.
          machine.copy_from_host("${xrayJson}", "/run/secrets/xray.json")
          machine.succeed("chmod 0400 /run/secrets/xray.json")

      def check_proxy_on():
          machine.succeed("test \"$(cat /etc/specialisation)\" = proxy")
          machine.wait_for_unit("xray.service")
          for prefix in ["0.0.0.0/1", "128.0.0.0/1"]:
              machine.wait_until_succeeds(f"ip -4 route show dev xray0 | grep -q '^{prefix} '", timeout=30)
          for prefix in ["::/1", "8000::/1"]:
              machine.wait_until_succeeds(f"ip -6 route show dev xray0 | grep -q '^{prefix} '", timeout=30)
          machine.wait_until_succeeds("resolvectl dns xray0 | grep -q 198.19.0.2", timeout=30)
          machine.succeed("resolvectl domain xray0 | grep -q '~\\.'")
          out = machine.succeed("resolvectl domain")
          assert re.search(r"^Global:\s*$", out, re.M), out

      # Requests that skip name resolution, so only the path decides.
      direct = "curl -sS --max-time 5 http://${publicIp}/"
      lan = "curl -sS --max-time 5 http://${serverIp}/"
      lan_dns = "dig +time=2 +tries=1 @${serverIp} web.test"
      bound = "curl -sS --max-time 5 --interface if!eth1 http://${publicIp}/"
      # `ip route get` shows a request would take the physical link.
      via_link = "ip route get ${publicIp} | grep -q 'dev eth1'"

      def check_only_lan():
          machine.succeed(via_link)
          for cmd in [direct, bound, lan_dns, lan_dns + " +tcp"]:
              machine.fail(cmd)
          machine.succeed(lan)

      def check_proxy_off():
          machine.fail("nft list table inet only_xray_egress")
          for cmd in [direct, bound, lan, lan_dns, lan_dns + " +tcp"]:
              machine.wait_until_succeeds(cmd, timeout=60)
          machine.fail("test -e /etc/specialisation")
          machine.fail("systemctl is-active xray.service")
          machine.fail("ip link show xray0")
          out = machine.succeed("resolvectl domain")
          assert re.search(r"^Global: ~\.$", out, re.M), out

      server.start()
      machine.start()
      server.wait_for_unit("nginx.service")
      server.wait_for_unit("dnsmasq.service")
      machine.wait_for_unit("multi-user.target")
      machine.copy_from_host("${flake}", "/home/alice/flake/flake.nix")
      machine.succeed("chown -R alice /home/alice/flake")
      write_secret()

      with subtest("base: no Xray, every domain to the global server"):
          check_proxy_off()
          machine.fail("systemctl cat xray.service")
          out = machine.succeed("os-spec")
          assert out.split("\n")[:2] == ["* base", "  proxy"], out
          machine.fail("os-spec nope")

      with subtest("os-spec proxy: routes, DNS and fake IPs through Xray"):
          as_alice("os-spec proxy")
          check_proxy_on()
          assert "* proxy" in machine.succeed("os-spec")
          out = machine.succeed("resolvectl query --cache=no web.test")
          assert re.search(r"web\.test: 198\.18\.\S+\s+-- link: xray0", out), out

      with subtest("a site is reached by name through the TUN"):
          out = machine.succeed("curl -sS --max-time 15 http://web.test/")
          assert out == "hello-from-web", out
          machine.succeed("journalctl -u xray.service | grep -q 'sniffed domain: web.test'")

      with subtest("a more specific route does not lead past Xray"):
          machine.succeed("ip route add 203.0.113.0/24 via ${serverIp}")
          check_only_lan()
          machine.succeed("ip route del 203.0.113.0/24")

      with subtest("a socket bound to the link does not get past Xray"):
          machine.fail(bound)

      with subtest("with Xray stopped, only the LAN is reachable"):
          machine.succeed("systemctl stop xray.service")
          check_only_lan()
          machine.succeed("systemctl start xray.service")
          check_proxy_on()

      with subtest("Xray comes back after a crash"):
          pid = machine.succeed("systemctl show -P MainPID xray.service").strip()
          machine.succeed("systemctl kill -s KILL xray.service")
          machine.wait_until_succeeds(f"pid=$(systemctl show -P MainPID xray.service); [ $pid != 0 ] && [ $pid != {pid} ]", timeout=60)
          check_proxy_on()

      with subtest("an Xray restart restores routes and DNS"):
          machine.succeed("systemctl restart xray.service")
          check_proxy_on()

      with subtest("os-spec base undoes it"):
          as_alice("os-spec base")
          check_proxy_off()
          assert machine.succeed("os-spec").startswith("* base")

      with subtest("os-switch in proxy: next generation, still proxy, base boots"):
          as_alice("os-spec proxy")
          assert boot_default().startswith("NixOS (Generation 1 "), boot_default()
          print(as_alice("os-switch machine -- --impure"))
          machine.succeed("test \"$(cat /etc/generation)\" = next")
          check_proxy_on()
          assert boot_default().startswith("NixOS (Generation 2 "), boot_default()

      with subtest("reboot comes back in the next generation without the proxy"):
          # Boots from the same disk, so its boot entries decide.
          machine.shutdown()
          machine.start()
          machine.wait_for_unit("multi-user.target")
          machine.succeed("test \"$(cat /etc/generation)\" = next")
          check_proxy_off()

      with subtest("plain nh os switch in proxy would make proxy the boot default"):
          write_secret()
          as_alice("os-spec proxy")
          check_proxy_on()
          as_alice("nh os switch . -H machine -- --impure")
          assert boot_default().startswith("NixOS (proxy) (Generation 2 "), boot_default()
    '';
}
