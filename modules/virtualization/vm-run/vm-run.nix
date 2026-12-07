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
        # Where a guest with storage sees it (_storage.nix); the launcher
        # checks it is mounted before a session starts.
        storageView = "/var/lib/vm-run-storage";
      };
      # Where the run's seed directory (vm-run.seeds) is mounted in the guest.
      seedMount = "/run/vm-run-seed";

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
              hypervisor = "qemu";
              # Defaults that a run overrides: the CPU model (microvm.nix's
              # `-cpu host`) by vm-run's choice per x86_64 host vendor, and the CPU
              # count and memory by `vm-run --cpus/--mem` (VM_RUN_CPU,
              # VM_RUN_CPUS and VM_RUN_MEM below; see _launcher.nix).
              vcpu = lib.mkDefault 2;
              mem = lib.mkDefault 4096;
              # No control socket: a run ends by killing QEMU.
              socket = null;
              # Per-run QEMU arguments, from the environment vm-run sets: the
              # vsock device for SSH, the run's public key as a systemd
              # credential, the shares, the memory, the CPU model, and the CPU
              # count when given (for repeated -cpu, -smp and -m QEMU takes the
              # later value). Devices are the virtio-mmio (`-device`)
              # variants on QEMU's `microvm` machine (x86_64), which has no
              # PCI bus, and PCI ones elsewhere (aarch64's `virt`).
              extraArgsScript =
                let
                  bus = if config.microvm.qemu.machine == "microvm" then "device" else "pci";
                  shareArgs = share: ''
                    args+=" -chardev socket,id=${share.tag},path=${share.socket}"
                    args+=" -device vhost-user-fs-${bus},chardev=${share.tag},tag=${share.tag}"
                  '';
                in
                "${pkgs.writeShellScript "vm-run-qemu-args" ''
                  args="-device vhost-vsock-${bus},guest-cid=$VM_RUN_CID"
                  args+=" -fw_cfg name=opt/io.systemd.credentials/vm-run.authorized_keys,file=$VM_RUN_DIR/key.pub"
                  ${lib.concatMapStrings shareArgs shares}
                  # virtiofsd maps the guest's memory, so it must be a shared
                  # file mapping (virtiofsd README, "Running"), of the run's
                  # memory size.
                  mem=''${VM_RUN_MEM:-${toString config.microvm.mem}M}
                  args+=" -object memory-backend-memfd,id=vm-run-mem,share=on,size=$mem"
                  args+=" -machine memory-backend=vm-run-mem -m $mem"
                  if [ -n "''${VM_RUN_CPU:-}" ]; then args+=" -cpu $VM_RUN_CPU"; fi
                  if [ -n "''${VM_RUN_CPUS:-}" ]; then args+=" -smp $VM_RUN_CPUS"; fi
                  echo "$args"
                ''}";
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

            # The guest's side of vm-run's network (_launcher.nix):
            # QEMU's user-mode network, inside a namespace that reaches only
            # the internet. DNS goes to pasta's forwarder; the user-mode
            # network's own DNS address would ask the namespace's empty
            # loopback.
            microvm.interfaces = lib.mkIf config.vm-run.internet [
              {
                type = "user";
                id = "net0";
                # QEMU's default NIC address (net/net.c), the most common one.
                mac = "52:54:00:12:34:56";
              }
            ];
            networking = {
              useNetworkd = true;
              useDHCP = false;
            };
            systemd.network.networks."10-uplink" = lib.mkIf config.vm-run.internet {
              matchConfig.Type = "ether";
              networkConfig.DHCP = "ipv4";
              dhcpV4Config.UseDNS = false;
              dns = [ guest.dns ];
            };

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
            exec ${guestConfig.microvm.declaredRunner}/bin/microvm-run
          '';
          inherit (guestConfig.vm-run) seeds storage;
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
