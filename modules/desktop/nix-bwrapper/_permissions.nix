# Flatpak permissions as a value: read from flags, as in the `finish-args` of a
# Flatpak manifest or of `flatpak override`, and turned into a nix-bwrapper module.
#
# A permission set has `shared`, `sockets`, `devices`, `features` and
# `persistent` (granted name -> true), `filesystems` (folder -> mode) and
# `sessionBus` / `systemBus` (D-Bus name -> policy). Meanings are those of
# flatpak-metadata(5) and flatpak-override(1).
{ lib }:
let
  grant =
    kind: name: permissions:
    lib.recursiveUpdate permissions { ${kind}.${name} = true; };
  setPolicy =
    kind: policy: name: permissions:
    lib.recursiveUpdate permissions { ${kind}.${name} = policy; };
  revoke =
    kind: name: permissions:
    permissions // { ${kind} = removeAttrs permissions.${kind} [ name ]; };

  # A folder without a mode suffix is read-write.
  grantFolder =
    folder: permissions:
    let
      withMode = builtins.match "(.*):([a-z-]+)" folder;
      name = if withMode == null then folder else lib.head withMode;
      mode = if withMode == null then "rw" else lib.last withMode;
    in
    lib.recursiveUpdate permissions { filesystems.${name} = mode; };

  flags = {
    share = grant "shared";
    unshare = revoke "shared";
    socket = grant "sockets";
    nosocket = revoke "sockets";
    device = grant "devices";
    nodevice = revoke "devices";
    allow = grant "features";
    disallow = revoke "features";
    persist = grant "persistent";
    filesystem = grantFolder;
    nofilesystem = revoke "filesystems";
    talk-name = setPolicy "sessionBus" "talk";
    own-name = setPolicy "sessionBus" "own";
    no-talk-name = revoke "sessionBus";
    system-talk-name = setPolicy "systemBus" "talk";
    system-no-talk-name = revoke "systemBus";
  };

  # Host paths of a Flatpak device. `all` is not accepted: the app's module must
  # name the devices it needs. `camera` is ours: Flatpak has only `all` for V4L2
  # cameras.
  devicePaths = {
    dri = "/dev/dri";
    input = "/dev/input";
    kvm = "/dev/kvm";
    shm = "/dev/shm";
    usb = "/dev/bus/usb";
    camera = "/dev/video*";
  };
in
{

  # Applied in order, starting from no permissions.
  fromFlags =
    lib.foldl'
      (
        permissions: argument:
        let
          parts = builtins.match "--([a-z-]+)=(.+)" argument;
          flag = lib.head parts;
        in
        if parts == null || !flags ? ${flag} then
          throw "nix-bwrapper: unknown permission `${argument}`; known flags: ${
            lib.concatMapStringsSep ", " (name: "--${name}=") (lib.attrNames flags)
          }"
        else
          flags.${flag} (lib.last parts) permissions
      )
      {
        shared = { };
        sockets = { };
        devices = { };
        features = { };
        persistent = { };
        filesystems = { };
        sessionBus = { };
        systemBus = { };
      };

  # `folderRoots`: host path of each folder name Flatpak defines (xdg-download).
  # `rejected` lists what nix-bwrapper can't be told to grant, each as the flag
  # that drops it; `module` grants the rest.
  toBwrapper =
    { folderRoots, permissions }:
    let
      folderPath =
        folder:
        let
          parts = lib.splitString "/" folder;
          root = lib.head parts;
        in
        if lib.hasPrefix "/" folder then
          folder
        else if folder != "~" && folderRoots ? ${root} then
          lib.concatStringsSep "/" ([ folderRoots.${root} ] ++ lib.tail parts)
        else
          null;

      # nix-bwrapper puts names between double quotes in the launcher, which
      # runs outside the sandbox: `$(...)` in one would run there.
      isPlain = name: builtins.match ''[^$`"\\]+'' name != null;

      check =
        flag: supported: granted:
        map (name: "--${flag}=${name}") (
          lib.attrNames (lib.filterAttrs (name: value: !(isPlain name && supported name value)) granted)
        );
      among =
        names: name: _:
        lib.elem name names;

      foldersWithMode =
        modes:
        map folderPath (
          lib.attrNames (lib.filterAttrs (_: mode: lib.elem mode modes) permissions.filesystems)
        );
      namesWithPolicy = policy: bus: lib.attrNames (lib.filterAttrs (_: p: p == policy) bus);
    in
    {
      rejected =
        check "unshare" (among [
          "network"
          "ipc"
        ]) permissions.shared
        ++ check "nosocket" (among (
          [
            "wayland"
            "pulseaudio"
            "cups"
          ]
          # X11 is not granted, so an app must do with Wayland.
          ++ lib.optionals (permissions.sockets ? wayland) [
            "x11"
            "fallback-x11"
          ]
        )) permissions.sockets
        ++ check "nodevice" (among (lib.attrNames devicePaths)) permissions.devices
        ++ check "disallow" (among [ ]) permissions.features
        ++ check "persist" (_: _: true) permissions.persistent
        ++ check "nofilesystem" (
          folder: mode:
          folderPath folder != null
          && lib.elem mode [
            "ro"
            "rw"
            "create"
          ]
        ) permissions.filesystems
        ++ check "no-talk-name" (
          _: policy:
          lib.elem policy [
            "talk"
            "own"
          ]
        ) permissions.sessionBus
        ++ check "system-no-talk-name" (_: policy: policy == "talk") permissions.systemBus;

      module = {
        fhsenv.opts = {
          unshareNet = !permissions.shared ? network;
          unshareIpc = !permissions.shared ? ipc;
        };
        sockets = {
          pulseaudio = permissions.sockets ? pulseaudio;
          cups = permissions.sockets ? cups;
        };
        mounts = {
          read = foldersWithMode [ "ro" ];
          readWrite = foldersWithMode [
            "rw"
            "create"
          ];
          sandbox = map (name: {
            inherit name;
            path = "$HOME/${name}";
          }) (lib.attrNames permissions.persistent);
        };
        dbus = {
          session = {
            talks = namesWithPolicy "talk" permissions.sessionBus;
            owns = namesWithPolicy "own" permissions.sessionBus;
          };
          system.talks = namesWithPolicy "talk" permissions.systemBus;
        };
      };

      network = permissions.shared ? network;
      wayland = permissions.sockets ? wayland;
      devices = lib.attrVals (lib.attrNames permissions.devices) devicePaths;
    };
}
