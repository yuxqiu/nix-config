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
