# vm-run: throwaway microVMs built from templates (the launcher is
# ./_launcher.nix).
#
# Each template in `programs.vm-run.templates` is a NixOS module added to the
# guest base below and built into a microvm.nix runner. Templates live in
# ./templates, one file each.
{ inputs, ... }:
{
  flake.modules.homeManager.vm-run =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.programs.vm-run;

      # Values the launcher and every guest both need. They are fixed, the
      # same in every guest and on every run, which also makes the guests
      # look alike to the programs inside them (user, uid, DNS address).
      guest = {
        # Where the guest mounts the run's `work` directory.
        workMount = "/work";
        # The guest's login user.
        user = "user";
        # The first uid NixOS gives a normal user, and the `users` group.
        uid = 1000;
        gid = 100;
        # An address no network uses (inside 169.254.0.0/16, link-local); pasta
        # answers DNS on it, and it is the guest's only nameserver.
        dns = "169.254.1.1";
        # QEMU's default NIC address (net/net.c), shared across backends.
        mac = "52:54:00:12:34:56";
        # Fixed virtual links, isolated per VM. IPv4 matches QEMU's user
        # network; IPv6 uses a private ULA prefix rather than the host LAN.
        network = {
          ipv4 = {
            address = "10.0.2.15";
            prefixLength = 24;
            gateway = "10.0.2.2";
          };
          ipv6 = {
            address = "fd00::15";
            prefixLength = 64;
            gateway = "fd00::2";
          };
        };
        # Where a guest with storage sees it (_storage.nix); the launcher
        # checks it is mounted before a session starts.
        storageView = "/var/lib/vm-run-storage";
      };
      # Where the run's seed directory (vm-run.seeds) is mounted in the guest.
      seedMount = "/run/vm-run-seed";

      tapInterface =
        guestConfig:
        let
          interfaces = guestConfig.microvm.interfaces;
          taps = lib.filter (interface: interface.type == "tap") interfaces;
        in
        if taps == [ ] then
          null
        else if lib.length interfaces != 1 then
          throw "vm-run: a TAP guest must declare exactly one network interface"
        else
          lib.head taps;

      # A guest's `vm-run.shares`, every one read through this check: a
      # share's socket path exists only for virtiofs, and QEMU's arguments
      # need it before NixOS would check an assertion.
      virtiofsShares =
        guestConfig:
        map (
          share:
          if share.proto == "virtiofs" then
            share
          else
            throw "vm-run.shares: share `${share.tag}` is not virtiofs; vm-run serves shares with virtiofsd only."
        ) guestConfig.vm-run.shares;

      # Every guest: the per-run plumbing vm-run relies on, and nothing from
      # the host unless a template adds it (a share, a seed, storage).
      guestBase =
        {
          config,
          lib,
          options,
          ...
        }:
        let
          shares = virtiofsShares config;
          microvmShare = options.microvm.shares.type.nestedTypes.elemType;
        in
        {
          imports = [
            inputs.microvm.nixosModules.microvm
            ./_backends/qemu.nix
            (import ./_storage.nix { inherit inputs guest; })
          ];

          options.vm-run = {
            user = lib.mkOption {
              type = lib.types.str;
              readOnly = true;
              default = guest.user;
              description = "The guest's login user.";
            };
            internet = lib.mkOption {
              type = lib.types.bool;
              description = "Whether the guest gets a network device with internet access (and nothing local; see _launcher.nix).";
            };
            seeds = lib.mkOption {
              type = lib.types.listOf lib.types.package;
              default = [ ];
              description = ''
                Programs vm-run runs on the host, as the calling user, before
                each boot, each with the same directory, empty at the start,
                as its argument. What they put there is copied into the guest
                user's home at boot (paths relative to the home, owner the
                guest user). Modules each add their own seeds, which write
                different paths, so their order does not matter.
              '';
            };
            # microvm.nix's own share type, virtiofs by default, but not
            # `microvm.shares` itself: for those, microvm.nix's runner sizes
            # the guest's memory when it is built, which `vm-run --mem` could
            # not change.
            shares = lib.mkOption {
              type = lib.types.listOf (
                microvmShare.substSubModules (
                  microvmShare.getSubModules ++ [ { proto = lib.mkDefault "virtiofs"; } ]
                )
              );
              default = [ ];
              description = ''
                Host directories the guest gets over virtiofs, each served by
                its own virtiofsd and mounted in the guest. `source` is read
                by the shell that starts QEMU, so it may name vm-run's per-run
                variables ($VM_RUN_DIR, $VM_RUN_SEED, $VM_RUN_STORAGE).
              '';
            };
          };

          config = {
            # The guest reuses this Home Manager configuration's package set
            # (the host's nixpkgs with its config and overlays, plus
            # Stylix's overlays), so most of its packages are the ones
            # already built or cached for the host.
            nixpkgs.pkgs = pkgs;
            # Only the user's kept paths (vm-run.storage) outlive a run, and
            # no NixOS state migration touches them.
            system.stateVersion = lib.trivial.release;

            # On every change to its mount table, systemd re-reads the whole
            # table (src/core/mount.c), so on hosts that mount and unmount
            # constantly (container runtimes, kubelet volumes, autofs) it
            # stops reacting after 5 events within 1 s and holds back mount
            # jobs until the second is over. A guest has a dozen mounts, all
            # at boot, where the limit protects nothing: its ~10 boot mounts
            # trip it two or three times, each stalling boot for up to a
            # second. An interval of 0 turns the limit off
            # (ratelimit_configured in src/basic/ratelimit.h). systemd reads
            # it from its own environment (docs/ENVIRONMENT.md), which
            # ManagerEnvironment= sets before the mount watcher starts; both
            # the initrd's and the system's manager need it.
            boot.initrd.systemd.managerEnvironment.SYSTEMD_DEFAULT_MOUNT_RATE_LIMIT_INTERVAL_SEC = "0";
            systemd.managerEnvironment.SYSTEMD_DEFAULT_MOUNT_RATE_LIMIT_INTERVAL_SEC = "0";

            microvm = {
              # Defaults overridden by vm-run --cpus/--mem at launch.
              # Each backend translates these values into VMM arguments.
              vcpu = lib.mkDefault 2;
              mem = lib.mkDefault 4096;
              # No control socket: a run ends by killing QEMU.
              socket = null;

            };

            # The work share is always there (vm-run maps directories into
            # it); the seed share when the template has seeds.
            vm-run.shares = [
              {
                tag = "work";
                source = "$VM_RUN_DIR/work";
                mountPoint = guest.workMount;
              }
            ]
            ++ lib.optional (config.vm-run.seeds != [ ]) {
              tag = "seed";
              source = "$VM_RUN_SEED";
              mountPoint = seedMount;
              readOnly = true;
            };
            # The host store, like microvm.nix's own store share, is mounted
            # by the initrd.
            fileSystems = lib.listToAttrs (
              map (
                share:
                lib.nameValuePair share.mountPoint {
                  device = share.tag;
                  fsType = "virtiofs";
                  options = [ (if share.readOnly then "ro" else "rw") ];
                  neededForBoot = share.source == "/nix/store";
                }
              ) shares
            );

            # Copied rather than used in place: the seed share is read-only, and
            # the guest changes or moves what it gets (forge moves the store
            # database into place).
            systemd.services.vm-run-seed = lib.mkIf (config.vm-run.seeds != [ ]) {
              wantedBy = [ "multi-user.target" ];
              before = [ "sshd.service" ];
              unitConfig = {
                RequiresMountsFor = seedMount;
              };
              serviceConfig = {
                Type = "oneshot";
                User = config.vm-run.user;
                Group = "users";
              };
              script = ''
                cp -rT --no-preserve=ownership ${seedMount} "$HOME"
              '';
            };

            # QEMU translates guest traffic to sockets. CH uses an owned
            # TAP in the filtered namespace; a separate passt experiment
            # can override this interface list to empty.
            microvm.interfaces = lib.mkIf config.vm-run.internet [
              (
                {
                  type = if config.microvm.hypervisor == "cloud-hypervisor" then "tap" else "user";
                  id = if config.microvm.hypervisor == "cloud-hypervisor" then "vmnet0" else "net0";
                  inherit (guest) mac;
                }
                // lib.optionalAttrs (config.microvm.hypervisor == "cloud-hypervisor") {
                  # Enable the TAP checksum/segmentation offloads supported
                  # by microvm.nix's CH runner (offloadOps).
                  offload = true;
                }
              )
            ];
            microvm.cloud-hypervisor.extraArgs =
              lib.mkIf
                (
                  config.vm-run.internet
                  && config.microvm.hypervisor == "cloud-hypervisor"
                  && config.microvm.interfaces == [ ]
                )
                [
                  "--net"
                  "mac=${guest.mac},vhost_user=true,socket=net.sock,vhost_mode=client"
                ];
            networking = {
              useNetworkd = true;
              useDHCP = false;
            };
            systemd.network.networks."10-uplink" = lib.mkIf config.vm-run.internet {
              matchConfig.Type = "ether";
              linkConfig = lib.mkIf (tapInterface config != null) {
                # Both TAP families are configured locally. Finish DAD
                # before vm-run reports that the guest has completed boot.
                RequiredForOnline = "routable";
                RequiredFamilyForOnline = "both";
              };
              networkConfig = {
                DHCP = if tapInterface config != null then "no" else "ipv4";
              }
              // lib.optionalAttrs (tapInterface config != null) {
                # The isolated TAP link has a configured router; accept no RA.
                IPv6AcceptRA = false;
              };
              address = lib.mkIf (tapInterface config != null) (
                map (network: "${network.address}/${toString network.prefixLength}") (lib.attrValues guest.network)
              );
              routes = lib.mkIf (tapInterface config != null) (
                map (network: { Gateway = network.gateway; }) (lib.attrValues guest.network)
              );
              dhcpV4Config.UseDNS = false;
              dns = [ guest.dns ];
            };
            systemd.targets.multi-user.wants = lib.mkIf (tapInterface config != null) [
              "network-online.target"
            ];

            users = {
              mutableUsers = false;
              # The login key arrives at boot (vm-run-authorized-keys below),
              # so the build sees no key and would otherwise refuse.
              allowNoPasswordLogin = true;
              users.${config.vm-run.user} = {
                isNormalUser = true;
                # vm-run maps the caller's uid to this one, so mapped
                # files belong to the guest user.
                inherit (guest) uid;
                group = "users";
                extraGroups = [ "wheel" ];
              };
            };
            # Root in a throwaway guest is not a boundary worth a password.
            security.sudo.wheelNeedsPassword = false;

            services.openssh = {
              enable = true;
              # Reached over vsock only.
              openFirewall = false;
              settings = {
                PasswordAuthentication = false;
                KbdInteractiveAuthentication = false;
                PermitRootLogin = "no";
              };
            };
            # The run's public key arrives as a systemd credential; sshd reads
            # keys from /etc/ssh/authorized_keys.d/%u on NixOS.
            systemd.services.vm-run-authorized-keys = {
              wantedBy = [ "multi-user.target" ];
              before = [ "sshd.service" ];
              serviceConfig = {
                Type = "oneshot";
                ImportCredential = "vm-run.authorized_keys";
              };
              script = ''
                install -D -m 0444 "$CREDENTIALS_DIRECTORY/vm-run.authorized_keys" \
                  /etc/ssh/authorized_keys.d/${config.vm-run.user}
              '';
            };

            documentation.enable = false;
            # Templates that want `nix` in the guest turn it on.
            nix.enable = lib.mkDefault false;
          };
        };

      # What the launcher needs from a template: the program that starts its
      # VM, its seed programs and its storage name.
      launcherTemplate =
        name: template:
        let
          guestConfig =
            (inputs.nixpkgs.lib.nixosSystem {
              modules = [
                guestBase
                template
              ];
            }).config;
          # One virtiofsd per share, as the user QEMU runs as, in QEMU's
          # namespaces (so it sees the directories vm-run maps into `work`).
          # vm-run's namespaces already confine it, so it starts no sandbox
          # of its own. It exits when QEMU disconnects, and vm-run's stop
          # kills it with QEMU's process group. Each socket is waited for
          # (polled) before QEMU starts, as QEMU connects at startup.
          # --announce-submounts: the guest sees filesystems mounted inside a
          # share (the directories vm-run maps into `work`) as separate ones,
          # so their inode numbers do not collide.
          # The flags follow microvm.nix's own virtiofsd-run script.
          # Socket paths are relative, to the run directory, where both
          # virtiofsd and QEMU start.
          startVirtiofsd = share: ''
            ${lib.getExe pkgs.virtiofsd} --socket-path=${share.socket} \
              --shared-dir="${share.source}" --sandbox=none --cache=${share.cache} \
              --announce-submounts ${lib.optionalString share.posixAcl "--posix-acl --xattr"} \
              ${lib.optionalString share.readOnly "--readonly"} ${lib.escapeShellArgs share.extraArgs} &
            pid=$!
            until [ -S ${share.socket} ]; do
              kill -0 "$pid" 2>/dev/null || { echo "vm-run: virtiofsd for ${share.tag} exited" >&2; exit 1; }
              sleep 0.05
            done
          '';
        in
        {
          runner = pkgs.writeShellScript "vm-run-${name}-start" ''
            set -eu
            ${lib.concatMapStrings startVirtiofsd (virtiofsShares guestConfig)}
            ${lib.optionalString
              (
                guestConfig.vm-run.internet
                && guestConfig.microvm.hypervisor == "cloud-hypervisor"
                && guestConfig.microvm.interfaces == [ ]
              )
              ''
                # Like virtiofsd, passt maps guest RAM. Start it only after
                # namespace filtering and the UID drop. Use QEMU user-mode
                # networking's default IPv4 lease and gateway, never the LAN's.
                # IPv6 uses a private per-VM ULA /64 (RFC 4193) for SLAAC,
                # with passt's documented fallback link-local router address.
                ${pkgs.passt}/bin/passt --foreground --one-off --vhost-user --socket net.sock \
                  -a ${guest.network.ipv4.address}/${toString guest.network.ipv4.prefixLength} -g ${guest.network.ipv4.gateway} \
                  -a ${guest.network.ipv6.address}/${toString guest.network.ipv6.prefixLength} -g fe80::1 \
                  --no-map-gw --map-guest-addr none \
                  --no-dhcp-dns --no-dhcp-search -t none -u none &
                pid=$!
                until [ -S net.sock ]; do
                  kill -0 "$pid" 2>/dev/null || { echo "vm-run: passt exited" >&2; exit 1; }
                  sleep 0.05
                done
              ''
            }
            exec ${guestConfig.microvm.declaredRunner}/bin/microvm-run
          '';
          inherit (guestConfig.vm-run) seeds storage;
          inherit (guestConfig.microvm) hypervisor;
          tap =
            if tapInterface guestConfig == null then
              null
            else
              {
                name = (tapInterface guestConfig).id;
                # microvm.nix's CH runner uses one RX/TX pair per build-time vCPU.
                multiQueue = guestConfig.microvm.vcpu > 1;
              };
        };
    in
    {
      options.programs.vm-run = {
        templates = lib.mkOption {
          type = lib.types.attrsOf lib.types.deferredModule;
          description = "vm-run templates: NixOS modules added to the guest base, by template name.";
        };
      };

      config = {
        # .cache/vm-run is not kept for its contents (each run deletes its
        # own directory) but so that runs' disk images live on disk rather
        # than in the tmpfs home. .local/share/vm-run holds the templates'
        # storage directories (vm-run.storage).
        persistence.directories = [
          ".cache/vm-run"
          ".local/share/vm-run"
        ];

        home.packages = [
          (pkgs.callPackage ./_launcher.nix {
            inherit guest;
            templates = lib.mapAttrs launcherTemplate cfg.templates;
          })
        ];
      };
    };
}
