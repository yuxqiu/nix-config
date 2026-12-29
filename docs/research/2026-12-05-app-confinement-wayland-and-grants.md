# App confinement: what bwrap leaves open on niri, and where grants come from

Research date: 2026-12-05. Questions: (1) what can an app sandboxed by nixpak
still do in niri, given that nixpak doesn't use `wp_security_context_v1`;
(2) how much per-app configuration a deny-by-default policy needs, and how
much of it existing Flatpak manifests already provide. Sources: niri v26.04
(`8ed0da4`, the version on cedrus), nixpak `de35dcd` (2026-11-26), waypak
`43e89a7` (2026-10-03), nix-bwrapper `6c36ea5` (2026-11-28), Flathub manifests
pinned per app below.

**Bottom line.** No mature Nix sandbox gives apps a security-context socket by default (section 4); nix-bwrapper has the strongest defaults otherwise (Flatpak's seccomp, D-Bus proxy, portals). A nixpak app gets niri's raw Wayland socket, so niri treats it
like any trusted client: it can read and write the clipboard at any time,
capture the screen, inject keys and pointer events, grab the keyboard as an
input method, list every window, and draw layer-shell overlays or a fake lock
screen. A security-context socket removes all of these, and the tool to create
one exists (way-secure). nixpak also installs no seccomp filter. Both can be
added through nixpak's existing options [untested]. For grants: 61% of the
`finish-args` of 20 Flathub manifests for apps on cedrus are covered by a
shared base policy or one on/off capability, 7% would be refused, and the rest
averages about 3 per app. Writing grants by hand from a deny-by-default base
is small; manifests are useful as a checklist, not as a policy.

## 1. What niri withholds from a security-context client

`src/niri.rs:2254-2352`: these globals are created with the filter
`client_is_unrestricted`, so a client connected through a security-context
listener never sees them (it is marked `restricted: true` in
`src/handlers/mod.rs:500-515`):

| Global | What a client on the raw socket can do with it |
|---|---|
| `wlr-layer-shell` | Draw surfaces above all windows: overlays, fake prompts |
| `ext-session-lock` | Lock the session with its own lock screen |
| `wlr-data-control`, `ext-data-control` | Read and replace the clipboard at any time, without focus |
| `security-context` | Create further contexts |
| `input-method` | Grab the keyboard while a text field is focused |
| `virtual-keyboard`, `wlr-virtual-pointer` | Inject keys and pointer events |
| `foreign-toplevel` | List every window's title and app id; activate/close windows |
| `ext-workspace` | Read and switch workspaces |
| `wlr-output-management` | Change monitor configuration |
| `wlr-screencopy` | Capture the screen |
| `gamma-control` | Change gamma (only on a TTY backend) |

Not filtered for anyone (ordinary per-window behaviour): keyboard input and
`wl_data_device` clipboard only while focused, `keyboard-shortcuts-inhibit`
(a focused app can hold niri's shortcuts), `idle-inhibit`, `xdg-activation`.

niri decides by restricted/unrestricted only; it has no per-app rules, so an
app that needs one of the globals above (a layer-shell tool, a typing tool
using virtual-keyboard) has to stay on the raw socket. waypak documents the
same split: re-granting one protocol to one app needs a compositor that
matches rules on the context (its README names umbriel and jay).

**D-Bus side doors in niri** (`src/dbus/*.rs`), reachable by any client that
can talk to them on the session bus: `org.gnome.Mutter.ScreenCast`,
`org.gnome.Shell.Screenshot`, `org.gnome.Shell.Introspect` (window list),
`org.gnome.Mutter.DisplayConfig`, `org.freedesktop.a11y.Manager` (keyboard
monitor), and `org.gnome.Mutter.ServiceChannel`, which hands out Wayland
connections created with `restricted: false`
(`src/dbus/mutter_service_channel.rs:27`). A D-Bus filter must never let a
confined app talk to these.

**X11.** xwayland-satellite connects to niri as an unrestricted client, and X11
clients can read each other's input. A confined app with the X11 socket
escapes the Wayland boundary.

## 2. What nixpak, nix-bwrapper and waypak do

| | nixpak `de35dcd` | nix-bwrapper `6c36ea5` | waypak `43e89a7` |
|---|---|---|---|
| Wayland | Binds the active raw socket (`modules/bubblewrap.nix:117`); optional `wayland-proxy-virtwl` (`modules/wayland-proxy.nix`) | Binds every `$XDG_RUNTIME_DIR/wayland-*` (`modules/socket.nix:68-83`) | way-secure security context (`lib/launcher.nix:214`) |
| seccomp | None (no match in the tree outside a passt patch) | Yes, terminal ioctls; nested user namespaces opt-in (`modules/fhsenv.nix`) | Yes, generated filter (`pkgs/seccomp-filters.nix`, `lib/launcher.nix:169`) |
| D-Bus | xdg-dbus-proxy, `dbus.policies` | xdg-dbus-proxy, `dbus.session.{talks,owns,calls}` | xdg-dbus-proxy |
| Portals | Flatpak shim with instance id | Fixed `instance-id = 0` (`modules/flatpak.nix`) | yes |
| Flatpak manifest import | No | `flatpak.manifestFile`, read through import from derivation (`runCommand` + `builtins.readFile`) | `lib.fromFlatpakManifest`, JSON only |
| Base | Plain bwrap | `buildFHSEnv` | Plain bwrap |
| Activity / licence | Active, widely used | Active | 3 stars, no licence file (code can't be copied) |

nixpak hooks that could add the two missing pieces [untested]:
`bubblewrap.package` (wrap bwrap so it receives `--seccomp <fd>`), and
`bubblewrap.sockets.wayland = false` plus `bubblewrap.bind.ro` of a tagged
socket created by way-secure in an outer launcher. nixpak has no generic
extra-arguments option.

**way-secure** (`git.sr.ht/~whynothugo/way-secure`, Rust, ISC, AUR 0.2.0):
registers a listening socket with `wp_security_context_manager_v1`
(`--socket-path` or `--socket-fd`, optional `--sandbox-engine`, `--app-id`,
`--instance-id`). Not in nixpkgs (no match for `security-context` in
`pkgs/` at the pinned rev); waypak packages it in `pkgs/way-secure.nix`.
Other helpers found: wlsctx (AGPL, 0 stars, built for podman), and a C gist
`wl-secure-launch`.

## 3. Flathub `finish-args` against a deny-by-default base

Script: classifies each argument as *covered* (shared base or one capability:
`wayland`, `fallback-x11`/`x11` (dropped, no X11), `pulseaudio`, `dri`,
`network`, `ipc`, `env`, `persist`, notifications, tray, MPRIS, dconf, GTK
config), *forbidden* (`home`, `host*`, `~`, `ssh-auth`, `gpg-agent`, `pcsc`,
`session-bus`, `system-bus`, `device=all`, `allow=devel`, secrets, gnome
keyring, kwallet, Flatpak portal), or *app-specific* (everything else).

| App | Commit | Args | Covered | Forbidden | Specific |
|---|---|---|---|---|---|
| com.slack.Slack | 45c58b1 | 17 | 9 | 4 | 4 |
| us.zoom.Zoom | aa823ed | 11 | 7 | 1 | 3 |
| org.gnome.Loupe | 66d1f0b | 8 | 4 | 1 | 3 |
| com.github.johnfactotum.Foliate | 0a36624 | 7 | 6 | 0 | 1 |
| io.mpv.Mpv | c56da61 | 16 | 9 | 2 | 5 |
| org.gnome.Calculator | 6d83df0 | 6 | 5 | 0 | 1 |
| org.gnome.FileRoller | 4899c85 | 7 | 4 | 1 | 2 |
| org.libreoffice.LibreOffice | 98ac207 | 16 | 10 | 1 | 5 |
| org.inkscape.Inkscape | eb9a012 | 10 | 5 | 1 | 4 |
| net.sapples.LiveCaptions | 189aa2f | 5 | 5 | 0 | 0 |
| io.frama.tractor.carburetor | db92552 | 10 | 10 | 0 | 0 |
| org.gnome.gitlab.YaLTeR.VideoTrimmer | 6337df4 | 5 | 5 | 0 | 0 |
| org.gnome.Snapshot | c6afae5 | 7 | 5 | 0 | 2 |
| com.github.PintaProject.Pinta | a9d1200 | 15 | 5 | 0 | 10 |
| com.github.flxzt.rnote | b9dfdc4 | 13 | 8 | 0 | 5 |
| com.obsproject.Studio | ef97b9e | 18 | 9 | 3 | 6 |
| org.localsend.localsend_app | 8f3cce5 | 9 | 6 | 0 | 3 |
| ai.jan.Jan | 7e1aee4 | 7 | 7 | 0 | 0 |
| com.github.ahrm.sioyek | 760f7f5 | 12 | 4 | 0 | 8 |
| org.gnome.Nautilus | 691dce1 | 10 | 5 | 1 | 4 |
| **Total** | | **209** | **128** | **15** | **66** |

Of the 66 app-specific arguments, 37 are file grants (mostly XDG user
directories, `/run/media`, gvfs), which a deny-by-default policy replaces with
the document portal or decides per app. 25 are D-Bus names: screensaver and
power inhibit, gvfs, session managers, NetworkManager/hostname1/login1/UPower
on the system bus, Avahi, Tracker, OnlineAccounts, and own names such as
`org.gnome.ArchiveManager1` and `org.libreoffice.LibreOfficeIpc0`. These names
are the part a hand-written config would otherwise find by trial.

Manifests also describe the Flatpak build, not the nixpkgs one: `--env` paths
point into `/app`, `--persist` paths mean nothing outside Flatpak, and app
data lives in `~/.var/app/<id>`, not where the Nix-installed app keeps it.

## 4. Which sandbox tools have these defaults

Second pass, 2026-12-05: three parallel searches (Nix-native wrappers, generic
tools usable from Nix, a GitHub code search for security-context in Nix repos),
each claim read in source at the commit given. Key claims rechecked by hand
are marked ✓.

| Tool @ commit | Licence, reach | Wayland security context | seccomp | D-Bus proxy | `.flatpak-info` |
|---|---|---|---|---|---|
| nixpak `de35dcd` | GPL-3, widely used | No, raw socket | None; issue #12 "Seccomp Rules" open since 2023-07-01 ✓ | Yes | Yes, with instance id |
| **nix-bwrapper** `6c36ea5` | GPL-3, 264 stars, active | No: `sockets.wayland` binds every `wayland-*` (`modules/socket.nix:71-75`) | **Always on**, ported from Flatpak: `add_key`/`keyctl`/`request_key`, `TIOCSTI`, `TIOCLINUX`, `ptrace`, user namespaces, mount (`build-fhsenv-bubblewrap/setup-seccomp.c:205-207, 247-251, 275`) ✓; VM test `tests/seccomp-probe.c` | Yes, `--filter` (`modules/dbus.nix:144`) | Yes, but fixed `instance-id = 0` (`modules/flatpak.nix:89`) |
| jail.nix `7cd53ac` | GPL-3 | No, raw socket | None by default (`add-seccomp` takes your own BPF) | Opt-in combinator | No |
| hakurei `367e10e` | MIT ✓, active (Rosa OS) | **Yes, by default**; `direct_wayland` is refused as insecure (`hst/config.go:210-212`) ✓ | **Always on**, Flatpak-derived, keyring, TTY ioctls, ptrace | Yes | No, deliberately |
| bubblejail 0.10.4 | GPL-3, not in nixpkgs | No, raw socket | Yes, but not keyring, ptrace or TIOCSTI | Yes | Opt-in, empty file |
| Fence 0.1.67 | Apache-2.0, in nixpkgs | No Wayland handling (CLI agents) | Yes: keyring, ptrace, TIOCSTI ✓ | No | No |
| syd 3.60.0, landrun, landrun-nix, firejail | various | No (firejail issue #5883 not implemented) | syd yes; landrun none | No | No |
| waypak `43e89a7` | **no licence** | Yes (way-secure) | Yes | Yes | ? |
| cellward `bdba0fd` | MIT, 4 stars | Yes, by default ✓ (`module/default.nix:1567-1570`, engine `vpn-zone`) | Yes ✓ | Yes | Yes |
| cloister `a71e839` | MIT, 0 stars | Yes, when `gui.enable` (default off) ✓ | Yes | Yes | Yes |
| Personal configs: DADA30000/dotfiles, otisdog8/nixos-dots (nixpak + helper that refuses the raw socket), roosemberth/dotfiles, menduz/mzde | no licence | Yes | some | some | some |

Notes:

- hakurei runs each app as its own uid with its own Go container runtime,
  not bwrap. Its repo has **no `.nix` files** at `367e10e` ✓, so the NixOS
  module is gone from it, and it writes no `.flatpak-info`, so how portals
  identify its apps is not established here.
- cellward is one author's system: 165,507 lines (Rust + Nix), 1,254 commits
  since 2026-08-19, docs in Russian, built around "zones" ✓. cloister targets
  shell tools in a project directory first; 36,169 lines, created 2026-10-08 ✓.
- nix-bwrapper has the hooks its own D-Bus proxy uses: `script.preCmds.stage1`
  / `stage2` (commands before bwrap) and `fhsenv.bwrap.additionalArgs`
  (`modules/fhsenv.nix:23`, `modules/dbus.nix:134, 176`) ✓. way-secure fits
  the same way: start it in a pre-command, bind its socket with an extra
  argument.
- No nixpkgs PR or issue mentions security-context sandboxing or way-secure;
  way-secure is not in nixpkgs.

## 5. nix-bwrapper closure cost, measured

Built with nix-bwrapper `6c36ea5` against the dotfiles' nixpkgs, desktop
preset with `sockets.x11 = false` (expression in the session scratchpad
`bwrapper-size/default.nix`), compared with the cedrus system closure
`kxh9rg2b…-nixos-system-pc-27.05.20261201.478c831` (8,413 paths):

| App | Unwrapped closure | Wrapped closure | Added by the wrapper | Of that, new to cedrus |
|---|---|---|---|---|
| sioyek | 1,406 MiB | 1,669 MiB | 44 paths, 262 MiB | 8 paths, 1.6 MiB |
| slack | 1,116 MiB | 1,461 MiB | 92 paths, 345 MiB | 6 paths, 0.9 MiB |

- The added bulk is the FHS base shared by every wrapper: `glibc-locales`
  alone is 222.6 MiB, then bash-interactive, shadow, gawk, gnutar, and `-dev`
  outputs of the app's inputs (gtk+3-dev, glib-dev, harfbuzz-dev). cedrus
  already has all of it, so each wrapper adds about 1-2 MiB there (its
  `fhsenv-rootfs` symlink tree, bwrap script, seccomp BPF, init). Both apps
  together: 2.5 MiB. On a host without that base, the first wrapper costs
  about 250 MiB once; later ones share it.
- **loupe fails to evaluate** under nix-bwrapper: `app.addPkgs` receives
  libglycin's `path-hook.sh`, a file, not a package ("is not of type
  `package'"). Other apps that propagate glycin hit the same error
  [unverified which]. Needs an upstream fix or an override before loupe can
  move.
- The desktop preset is too loose for this repo's base policy:
  `sockets.x11 = mkDefault true`, `fhsenv.opts.unshareUser = mkDefault
  false`, `allowNestedUserNamespaces = mkDefault true`, and it talks to
  `org.freedesktop.portal.Flatpak` (`presets/desktop.nix`). The backend uses
  its own preset.

## Unverified

- The nixpak hooks above (seccomp through a wrapped `bubblewrap.package`,
  tagged socket through `bind.ro`).
- Which cedrus apps need a global that a restricted client loses (candidates:
  layer-shell tools such as pointer, wlr-which-key, wayscriber; handy if it
  types through virtual-keyboard).
- Whether niri can stop a focused app from inhibiting its shortcuts per window.
