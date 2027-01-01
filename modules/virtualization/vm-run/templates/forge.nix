# vm-run template `forge`: the `agent` template, booted from the host's
# /nix/store (read-only) with a copy of the host's store database, so
# everything the host has built counts as built in the guest: a build check of
# a flake the host builds reuses the host's outputs instead of rebuilding them.
{
  flake.modules.homeManager.vm-run =
    { config, pkgs, ... }:
    let
      agentTemplate = config.programs.vm-run.templates.agent;

      # Where the host store is mounted in the guest, as the lower layer of
      # its /nix/store overlay.
      hostStoreMount = "/nix/.ro-store";
      # Where the host store database travels in the seed, relative to the
      # guest user's home; the guest moves it into place at boot.
      hostStoreDbSeedDir = ".vm-run-host-store-db";

      hostStoreDbSeed = pkgs.writeShellApplication {
        name = "vm-run-host-store-db-seed";
        runtimeInputs = with pkgs; [
          coreutils
          sqlite
        ];
        text = ''
          seed=$1
          # A snapshot of the host's store database. VACUUM INTO reads in one
          # transaction, so the copy is consistent while the host keeps
          # writing (sqlite.org/lang_vacuum.html). mode=ro: the database is
          # root's, readable by everyone.
          mkdir "$seed/${hostStoreDbSeedDir}"
          sqlite3 'file:/nix/var/nix/db/db.sqlite?mode=ro' \
            "VACUUM INTO '$seed/${hostStoreDbSeedDir}/db.sqlite'"
          # The schema version goes with it, so a guest Nix that does not
          # know the host's schema refuses the database instead of misreading
          # it.
          cp /nix/var/nix/db/schema "$seed/${hostStoreDbSeedDir}/schema"
        '';
      };
    in
    {
      programs.vm-run.templates.forge =
        { config, lib, ... }:
        let
          home = config.users.users.${config.vm-run.user}.home;
        in
        {
          imports = [ agentTemplate ];

          vm-run.seeds = [ hostStoreDbSeed ];
          vm-run.shares = [
            {
              tag = "store";
              source = "/nix/store";
              mountPoint = hostStoreMount;
              readOnly = true;
              # Store paths never change once valid, and the guest uses only
              # those valid at boot (its database snapshot), so it caches
              # them without asking the host.
              cache = "always";
            }
          ];

          microvm = {
            # The store comes from the share, so microvm.nix builds no store
            # image.
            storeOnDisk = false;
            # The host database below already lists the guest's closure (the
            # runner is built on the host before it boots).
            registerClosure = false;
          };
          # The share is the lower layer of the agent template's store
          # overlay; microvm.nix would take it from `microvm.shares`, which
          # vm-run does not use.
          fileSystems."/nix/store".overlay.lowerdir = lib.mkForce [ hostStoreMount ];

          # Nix locks an output path through `<path>.lock` beside it, and a
          # build that fails or is still running on the host leaves that file
          # in the store, readable by root only. The share is served as the
          # calling user, so not even the guest's root can open or delete it,
          # and building that path here would fail with "opening lock file:
          # Permission denied". A whiteout (a 0/0 character device, kernel
          # Documentation/filesystems/overlayfs.rst) in the overlay's upper
          # layer hides each one; it must be there before the overlay is
          # mounted. Locks the host makes during the run are not covered.
          boot.initrd.systemd.services.vm-run-host-store-locks =
            let
              upperDir = "/sysroot${config.fileSystems."/nix/store".overlay.upperdir}";
            in
            {
              requiredBy = [ "sysroot-nix-store.mount" ];
              before = [ "sysroot-nix-store.mount" ];
              # Creates the upper layer's directory (NixOS's overlayfs.nix).
              requires = [ "rw-sysroot-nix-store.service" ];
              after = [ "rw-sysroot-nix-store.service" ];
              unitConfig = {
                DefaultDependencies = false;
                RequiresMountsFor = [
                  "/sysroot${hostStoreMount}"
                  upperDir
                ];
              };
              serviceConfig = {
                Type = "oneshot";
                # The initrd starts the mount's dependencies again after the
                # mount; the upper layer must not change then.
                RemainAfterExit = true;
              };
              script = ''
                for lock in /sysroot${hostStoreMount}/*.lock; do
                  # Store paths that end in .lock (a Cargo.lock) are readable.
                  if ! { : < "$lock"; } 2>/dev/null; then
                    mknod "${upperDir}/''${lock##*/}" c 0 0
                  fi
                done
              '';
            };

          # The host database replaces the guest's before the Nix daemon first
          # opens it. Same filesystem (the tmpfs root), so the move is a
          # rename.
          systemd.services.vm-run-host-store-db = {
            requiredBy = [ "nix-daemon.service" ];
            before = [ "nix-daemon.service" ];
            after = [ "vm-run-seed.service" ];
            requires = [ "vm-run-seed.service" ];
            serviceConfig.Type = "oneshot";
            script = ''
              install -d -m 0755 /nix/var/nix/db
              mv ${home}/${hostStoreDbSeedDir}/db.sqlite ${home}/${hostStoreDbSeedDir}/schema /nix/var/nix/db/
              chown root:root /nix/var/nix/db/db.sqlite /nix/var/nix/db/schema
              rmdir ${home}/${hostStoreDbSeedDir}
            '';
          };
        };
    };
}
