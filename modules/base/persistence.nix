{ inputs, lib, ... }:
let
  entries =
    description:
    lib.mkOption {
      type = with lib.types; listOf (either str attrs);
      default = [ ];
      inherit description;
    };
in
{
  flake-file.inputs.preservation.url = "github:nix-community/preservation";

  # State a module needs to survive a reboot on hosts whose root is wiped at
  # boot. Declared for every NixOS and Home Manager config so any module can
  # set it; only `nixos.persistence` (below) reads it, so elsewhere it has no
  # effect. NixOS paths are absolute, Home Manager paths relative to the home
  # directory. Entries are passed to nix-community/preservation unchanged (a
  # path, or an attribute set such as { directory = ...; mode = ...; }). Its
  # tmpfiles rules set the declared owner and mode at every boot, so an entry
  # whose path is not root's (or the user's) with mode 0755 (0644 for a file)
  # declares them, from upstream's options where they exist. When the program
  # sets the mode itself at every start, the entry uses `programSetsMode`.
  flake.modules.generic.base = {
    options.persistence = {
      # For a kept directory whose program sets its mode at every start
      # (systemd re-applies StateDirectoryMode=/CacheDirectoryMode=; usbmuxd
      # chmods /var/lib/lockdown). The ":" is tmpfiles' create-only form: it
      # never changes an existing directory, so the program's mode is the
      # only one applied. Under preservation systemd has already made the
      # directory when mounting it, so the number is not used either; if
      # tmpfiles ever creates the directory, 0700 makes it too strict rather
      # than too loose until the program starts and sets its own mode.
      programSetsMode = lib.mkOption {
        type = lib.types.str;
        readOnly = true;
        default = ":0700";
        description = "Mode for a kept directory whose program sets its own mode at every start.";
      };
      directories = entries "Directories to keep across reboots.";
      # A kept file is a bind mount, which rename() cannot replace: list a
      # file only if its program writes it in place, otherwise keep its
      # directory.
      files = entries "Files to keep across reboots; only files written in place.";
    };
  };

  # Root on tmpfs, wiped at every boot, so state survives only where a module
  # or the host lists it in `persistence`; files dropped anywhere else (shell
  # startup, autostart, user units) are gone after a reboot. The host mounts
  # its persistent filesystem and sets `persistence.storage` to it; every
  # listed path is bind-mounted from the same path under that mount by
  # nix-community/preservation: systemd mount units, and systemd-tmpfiles
  # rules that set each kept path's declared owner and mode (default root or
  # the user, 0755 for directories and 0644 for files) at every boot.
  flake.modules.nixos.persistence =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      inherit (config.persistence) storage;
      preserved = config.preservation.preserveAt.${storage};
      # Without it file managers list every kept path as a mount.
      mountOptions = [ "x-gvfs-hide" ];

      # The kept paths of the system or of one user, as absolute live paths.
      # Preservation adds the missing parents of per-user paths to the users'
      # lists as `_intermediate` entries; those are not kept.
      keptIn =
        { directories, files, ... }:
        let
          kept = lib.filter (entry: entry.how != "_intermediate");
        in
        map (d: d.directory) (kept directories) ++ map (f: f.file) (kept files);

      # Moves a path listed for the first time onto the storage before it is
      # mounted, so content a program wrote before the path was listed is
      # kept. Without this, an empty storage directory or file (made by
      # systemd or tmpfiles) is mounted over the live content, which is lost
      # at reboot. Skipped: paths already on the storage, missing live, links
      # (Home Manager's) and mounts.
      #
      # persistence-capture PATH...: paths whose parents only root can change.
      # persistence-capture --user NAME HOME PATH...: paths in HOME, moved as that
      # user. They control the directories above these paths, here and on the
      # storage, and could point root at any other place with a link.
      captureNewlyKept = pkgs.writeShellApplication {
        name = "persistence-capture";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.util-linux
        ];
        text = ''
          storage=${lib.escapeShellArg storage}
          # Unmounted, the storage path is a directory on the tmpfs: a move
          # would land on the wiped root.
          if ! mountpoint -q "$storage"; then
            echo "persistence-capture: $storage is not mounted, nothing moved" >&2
            exit 1
          fi

          # Makes the directories above $1 that the storage lacks, with the live
          # ones' owner and mode.
          make_parents() {
            local parent="" part parts
            IFS=/ read -ra parts <<<"$(dirname "''${1#/}")"
            for part in "''${parts[@]}"; do
              [ "$part" = . ] && continue
              parent="$parent/$part"
              if [ ! -d "$storage$parent" ]; then
                mkdir "$storage$parent" &&
                  chown --reference="$parent" "$storage$parent" &&
                  chmod --reference="$parent" "$storage$parent" || return 1
              fi
            done
          }

          if [ "''${1-}" = --user ]; then
            user="$2"
            home="$3"
            shift 3
            # No home yet (the first activation): nothing to move.
            [ -d "$home" ] || exit 0
            make_parents "$home/."
            exec setpriv --reuid "$user" --regid "$(id -g "$user")" --init-groups --inh-caps=-all \
              "$0" "$@"
          fi

          status=0
          for live in "$@"; do
            stored="$storage$live"
            if [ -e "$stored" ] || [ -L "$stored" ] || [ ! -e "$live" ] || [ -L "$live" ] || mountpoint -q "$live"; then
              continue
            fi
            if ! make_parents "$live"; then
              echo "persistence-capture: could not move $live: no directory for it on the persistent storage" >&2
              status=1
              continue
            fi
            # Copied under a staging name and renamed into place, so a copy
            # that fails partway never sits at the final name, where the next
            # run would take it as already kept and mount it over the live
            # data. The live copy is removed only after the rename.
            stage="$stored.persistence-capture"
            if [ -e "$stage" ] || [ -L "$stage" ]; then
              echo "persistence-capture: $stage is left from a failed run; remove it, then switch again" >&2
              status=1
              continue
            fi
            if cp -a -- "$live" "$stage" && mv -T -- "$stage" "$stored" && rm -rf --one-file-system -- "$live"; then
              echo "persistence-capture: moved $live to the persistent storage"
            else
              echo "persistence-capture: could not move $live to $stored" >&2
              status=1
            fi
          done
          exit "$status"
        '';
      };
    in
    {
      imports = [ inputs.preservation.nixosModules.preservation ];

      options.persistence.keptPaths = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        readOnly = true;
        default = keptIn preserved ++ lib.concatMap keptIn (lib.attrValues preserved.users);
        description = "Every kept path, system and Home Manager, as an absolute live path (read by os-install --keep-state, through hostFacts).";
      };

      options.persistence.storage = lib.mkOption {
        type = lib.types.str;
        example = "/disk";
        description = "Mount point of the host's persistent filesystem; listed paths are bind-mounted from under it.";
      };

      config = {
        # Needed by every host: UID/GID allocation, systemd state (timers,
        # random seed), the journal, and the machine identity.
        persistence.directories = [
          # UID/GID allocation (uid-map, gid-map), read when activation
          # creates users, which runs in the initrd.
          {
            directory = "/var/lib/nixos";
            mode = "0755";
            inInitrd = true;
          }
          {
            directory = "/var/lib/systemd";
            mode = "0755";
          }
          {
            directory = "/var/log";
            mode = "0755";
          }
        ];
        persistence.files = [
          # Read by systemd before stage 2, so mounted in the initrd. Empty
          # on a fresh storage (tmpfiles creates it); systemd then generates
          # an id and writes it through the bind mount.
          {
            file = "/etc/machine-id";
            mode = "0444";
            inInitrd = true;
          }
        ];
        # That bind mount is writable, so systemd writes a newly generated id
        # straight to it. The commit unit saves an id systemd kept on a tmpfs
        # over a read-only file; here it has nothing to save and fails ("not
        # on a temporary file system").
        systemd.suppressedSystemUnits = [ "systemd-machine-id-commit.service" ];

        fileSystems."/" = lib.mkForce {
          device = "none";
          fsType = "tmpfs";
          options = [
            "defaults"
            "mode=755"
          ];
        };
        # Some kept paths are mounted in the initrd (`inInitrd` above), so the
        # storage is too. The host declares the filesystem itself.
        fileSystems.${storage}.neededForBoot = true;

        preservation.enable = true;
        preservation.preserveAt.${storage} = {
          commonMountOptions = mountOptions;
          inherit (config.persistence) directories files;
          # Home Manager configs list paths relative to the home directory.
          users = lib.mapAttrs (_: home: {
            commonMountOptions = mountOptions;
            inherit (home.persistence) directories files;
          }) config.home-manager.users;
        };

        # A zone set with timedatectl lives in /etc/localtime, which is rebuilt
        # every boot. With no declared zone, keep the link on the persistent
        # filesystem: saved at shutdown (while it is still mounted), restored
        # at boot only if /etc/localtime is missing, so a config switch never
        # undoes a zone set during the session.
        system.activationScripts.restore-localtime = lib.mkIf (config.time.timeZone == null) {
          deps = [ "etc" ];
          text = ''
            if [ ! -e /etc/localtime ] && [ ! -L /etc/localtime ] && [ -L ${storage}/etc/localtime ]; then
              ln -s "$(readlink ${storage}/etc/localtime)" /etc/localtime
            fi
          '';
        };
        systemd.services.save-localtime = lib.mkIf (config.time.timeZone == null) {
          description = "Keep the timezone set with timedatectl across reboots";
          wantedBy = [ "multi-user.target" ];
          unitConfig.RequiresMountsFor = [ storage ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStop = pkgs.writeShellScript "save-localtime" ''
              if [ -L /etc/localtime ]; then
                mkdir -p ${storage}/etc
                cp -P --remove-destination /etc/localtime ${storage}/etc/localtime
              fi
            '';
          };
        };

        # Activation runs before a switch starts new mount units and before
        # systemd-tmpfiles creates empty storage paths for new entries.
        system.activationScripts.persistence-capture = {
          deps = [
            "users"
            "groups"
          ];
          text =
            lib.concatMapStringsSep "\n" (args: "${lib.getExe captureNewlyKept} ${lib.escapeShellArgs args}")
              (
                [ (keptIn preserved) ]
                ++ map (
                  user:
                  [
                    "--user"
                    user.username
                    user.home
                  ]
                  ++ keptIn user
                ) (lib.attrValues preserved.users)
              );
        };

        # sudo records who has seen its first-use lecture in /var/db/sudo,
        # which is not kept, so the lecture would show after every boot.
        security.sudo.extraConfig = "Defaults lecture=never";

        # /etc is rebuilt every boot, so users and passwords come only from the
        # config; a password set with `passwd` would not survive.
        users.mutableUsers = false;

        # With immutable users, initialPassword/password become the actual
        # password and override hashedPassword (NixOS users-groups.nix
        # precedence), in plain text in the store.
        assertions = lib.concatLists (
          lib.mapAttrsToList (name: user: [
            {
              # As a system path, root would move it through directories the
              # user controls (persistence-capture).
              assertion = !user.isNormalUser || !lib.any (lib.hasPrefix "${user.home}/") (keptIn preserved);
              message = "modules/base/persistence.nix: list kept paths in ${user.home} in ${name}'s Home Manager config, not in the system's.";
            }
            {
              assertion = !user.isNormalUser || user.hashedPasswordFile != null || user.hashedPassword != null;
              message = "modules/base/persistence.nix: users are immutable, so ${name} needs hashedPasswordFile (e.g. a sops secret with neededForUsers = true) or cannot log in.";
            }
            {
              assertion = user.initialPassword == null && user.password == null;
              message = "modules/base/persistence.nix: users are immutable, so ${name}'s initialPassword/password would be the real password, in plain text; use hashedPasswordFile.";
            }
          ]) config.users.users
        );
      };
    };
}
