# vm-run template storage (`vm-run.storage`), a guest module imported by the
# guest base in ./_guest.nix.
#
# A template with storage gets a host directory over virtiofs that keeps the
# guest user's `persistence` paths (its Home Manager config's lists) across
# runs; the launcher creates it (./_launcher.nix). Home Manager also links
# files into kept directories (an agent's settings and skills). Those links
# belong to one build, so they stay out of the storage: the guest sees the
# storage through mergerfs, with a read-only layer on top that holds, for
# this build, every link Home Manager makes inside a kept directory, pointing
# where activation would point it. A path in the layer hides the same path in
# the storage; every write goes to the storage; an entry of the layer cannot
# be written through, deleted or renamed. Activation finds its links already
# in place and writes none of them (it skips links that already point at the
# new generation, Home Manager's modules/files.nix). Files Home Manager writes
# as real files at activation (Codex's config.toml) are not in the layer and
# land in the storage. The kept paths are bind-mounted from that view, as on
# the host (modules/base/persistence.nix).
{ inputs, guest }:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.vm-run;
  inherit (cfg) user;
  home = config.users.users.${user}.home;

  # Where the storage directory is mounted, where the layer is copied at
  # boot, and the mergerfs view of the two.
  shareMount = "/run/vm-run-storage";
  layerDir = "/run/vm-run-storage-layer";
  viewMount = guest.storageView;

  homeManagerUser =
    config.home-manager.users.${user}
      or (throw "vm-run.storage: the template must import Home Manager's NixOS module and configure the guest user `${user}`; storage keeps that config's `persistence` paths.");
  persistence =
    homeManagerUser.persistence
      or (throw "vm-run.storage: the guest user's Home Manager config must import generic.base, which declares `persistence`.");

  # The kept paths as preservation resolves them (absolute). Preservation
  # adds the missing parents of a user's paths as `_intermediate` entries;
  # those are not kept.
  preserved = config.preservation.preserveAt.${viewMount}.users.${user};
  withoutIntermediate = lib.filter (entry: entry.how != "_intermediate");
  keptDirectories = map (d: d.directory) (withoutIntermediate preserved.directories);
  keptFiles = map (f: f.file) (withoutIntermediate preserved.files);

  # For each file Home Manager links inside a kept directory, a link at the
  # same path (as under the storage) to `<home-files>/<path in home>`.
  # Activation links every file or link of home-files (`find -type f -or
  # -type l`, modules/files.nix), so those are the entries taken. A kept file
  # that Home Manager also writes fails the build: the kept copy and Home
  # Manager's file would claim the same path.
  layer =
    let
      homeFiles = homeManagerUser.home-files;
      inHome = path: lib.removePrefix "${home}/" path;
    in
    pkgs.runCommandLocal "vm-run-storage-layer" { } ''
      for file in ${lib.escapeShellArgs (map inHome keptFiles)} ; do
        if [ -e "${homeFiles}/$file" ] || [ -L "${homeFiles}/$file" ] ; then
          echo "vm-run storage: Home Manager writes the kept file ~/$file; keep its directory instead" >&2
          exit 1
        fi
      done
      mkdir -p "$out"
      for dir in ${lib.escapeShellArgs (map inHome keptDirectories)} ; do
        [ -d "${homeFiles}/$dir" ] || continue
        (cd ${homeFiles} && find "$dir" \( -type f -or -type l \) -print0) |
          while IFS= read -r -d "" path ; do
            mkdir -p "$out${home}/$(dirname "$path")"
            ln -s "${homeFiles}/$path" "$out${home}/$path"
          done
      done
    '';
in
{
  # Imported by every guest, so that `preservation` is declared even where
  # storage is off; it does nothing until enabled below.
  imports = [ inputs.preservation.nixosModules.preservation ];

  options.vm-run.storage = lib.mkOption {
    type = lib.types.nullOr (lib.types.strMatching "[a-z0-9-]+");
    default = null;
    description = ''
      Name of the host directory that keeps the guest user's `persistence`
      paths (its Home Manager config's lists) across runs; vm-run creates it
      under $XDG_DATA_HOME/vm-run/storage (~/.local/share by default).
      Templates with the same name share one directory, also while running
      at the same time. Needs Home Manager's NixOS module, with the guest
      user's config importing generic.base. null: nothing outlives a run.
    '';
  };

  config = lib.mkIf (cfg.storage != null) {
    # The launcher sets $VM_RUN_STORAGE to the host directory.
    vm-run.shares = [
      {
        tag = "storage";
        source = "$VM_RUN_STORAGE";
        mountPoint = shareMount;
      }
    ];

    preservation = {
      enable = true;
      preserveAt.${viewMount}.users.${user} = {
        inherit (persistence) directories files;
      };
    };

    fileSystems.${viewMount} = {
      device = "${layerDir}=RO:${shareMount}=RW";
      fsType = "fuse.mergerfs";
      depends = [ shareMount ];
      # Not a device, nothing to check.
      noCheck = true;
      options = [
        # A failure here (the layer unit, the mount) fails these units only,
        # not local-fs.target: boot goes on, and vm-run lists the failed
        # units and refuses the session, where an emergency shell would leave
        # the run waiting.
        "nofail"
        # nofail also drops the ordering before local-fs.target
        # (systemd.mount(5)); the kept paths' tmpfiles rules must not run
        # before the view exists.
        "x-systemd.before=local-fs.target"
        # New files go to the first branch that takes them: the storage,
        # the only writable one.
        "category.create=ff"
        "x-systemd.requires=vm-run-storage-layer.service"
      ];
    };
    system.fsPackages = [ pkgs.mergerfs ];

    # mergerfs reports a directory's owner and mode from the first branch
    # that has it, the layer, and acts only on writable branches. So the
    # layer's directories must belong to the guest user (a copy of the store
    # layer, made at boot), and every kept directory must exist in the
    # storage before the mount, or the guest user could not write there.
    systemd.services.vm-run-storage-layer = {
      unitConfig = {
        DefaultDependencies = false;
        RequiresMountsFor = [ shareMount ];
      };
      path = [ pkgs.util-linux ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        install -d -o ${user} -g users ${shareMount}${home}
        for dir in ${lib.escapeShellArgs keptDirectories} ; do
          runuser -u ${user} -- mkdir -p "${shareMount}$dir"
        done
        mkdir -p ${layerDir}
        cp -rP --no-preserve=mode,ownership ${layer}/. ${layerDir}/
        chown -hR ${user}:users ${layerDir}
        # Read-only below mergerfs too: a rename over a layer path would
        # otherwise also remove the layer's entry.
        mount --bind -o ro ${layerDir} ${layerDir}
      '';
    };

    # A program that renames a file over a path the layer has (a settings
    # file it rewrites) puts that file in the storage, where the layer hides
    # it; so does a file kept before Home Manager took over its path. Such
    # files are named at boot and the unit fails; vm-run lists it, and the
    # owner deletes those files from the host's storage directory.
    systemd.services.vm-run-storage-hidden = {
      wantedBy = [ "multi-user.target" ];
      unitConfig.RequiresMountsFor = [
        viewMount
        shareMount
      ];
      serviceConfig.Type = "oneshot";
      script = ''
        cd ${layerDir}
        hidden=0
        while IFS= read -r -d "" path ; do
          if [ -e "${shareMount}/$path" ] || [ -L "${shareMount}/$path" ] ; then
            echo "vm-run storage: $path is in the storage but hidden by this build's Home Manager file" >&2
            hidden=1
          fi
        done < <(find . -type l -printf '%P\0')
        exit $hidden
      '';
    };

    assertions = [
      {
        assertion = persistence.directories ++ persistence.files != [ ];
        message = "vm-run.storage is set to `${cfg.storage}`, but the guest user's Home Manager config lists no `persistence` paths, so it would keep nothing.";
      }
    ];
  };
}
