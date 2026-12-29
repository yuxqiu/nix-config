# Opt-in app sandboxes: which one covers the permissions cedrus's apps need

Research date: 2026-12-29. Question: is there a mature, opt-in replacement for
flatnix that takes Flathub's permissions and covers what these apps need?
Extends `2026-12-05-app-confinement-wayland-and-grants.md` (sections 2 and 4).
Read in source: nix-bwrapper `0d62c9e` (v1.6.0), nixpak `b85d340`, Flatpak
`7f83d9e`, nix-flatpak (HEAD of 2026-12-29), hakurei `6854797`, bubblejail
`68e19ce`, flatnix `c2c267b` (v0.4.0).

**Bottom line.** Flatpak is the only one that covers every permission without
code of our own. nix-bwrapper comes second and needs three additions. nixpak
lacks a syscall filter.

## Maturity (GitHub API)

| Project | Created | Stars | Main author's commits |
|---|---|---|---|
| Flatpak | 2016-05 | 5161 | many authors |
| nix-flatpak | 2023-10 | 1003 | not checked |
| nixpak | 2022-06 | 723 | 162 (next human: 22) |
| bubblejail | 2020-01 | 535 | not checked |
| nix-bwrapper | 2024-02 | 266 | 102 (next: 3) |
| flatnix | 2026-12-13 | 4 | 2026 (sole author) |

## Coverage

| Need | Flatpak | nix-bwrapper | nixpak |
|---|---|---|---|
| Flathub permissions | native | `flatpak.manifestFile`, partial | no |
| Network per app | yes | yes | yes |
| GPU only | `--device=dri` | no option: always `--dev-bind /dev /dev` | `bind.dev` |
| Folders, file chooser portal | yes | yes | yes |
| D-Bus filter, session and system | yes | yes | yes |
| Syscall filter (keyring, TIOCSTI, ptrace) | yes (`common/flatpak-run.c:2037-2102`) | yes | none |
| Wayland security context | yes (`common/flatpak-run-wayland.c:163-241`) | no, binds every `wayland-*` | no |
| Apps not on Flathub | no | yes | yes |

Probe run in both Nix sandboxes (2026-12-29, no compositor or D-Bus):

- nix-bwrapper: 146 `/dev` entries, the same as the host; keyring blocked,
  seccomp mode 2. With `fhsenv.bwrap.additionalArgs = [ "--dev /dev"
  "--dev-bind-try /dev/dri /dev/dri" ]` (an option marked internal): 14 entries.
- nixpak: 14 `/dev` entries; kernel keyring reachable, seccomp mode 0.
- Both hide the home directory.

nix-bwrapper's manifest import (`modules/flatpak.nix:96-190`), checked on a
generated launcher: network and `:ro` folders are applied; `--device` is
ignored; `--filesystem=xdg-download` without a suffix (Slack's only folder
grant) is dropped. The manifest is read by import from derivation.

nix-flatpak pins an app with `commit = "<hash>"`; pinned apps are not updated
(README, lines 223 and 310). It does not put the app in the Nix store.

Others: hakurei has its own section below.
bubblejail has no security context
(2026-12-05 note). waypak: 3 stars and no licence at the 2026-12-05 check.

## hakurei

Read in the full history (3,239 commits since 2024-07-09, nearly all by one
author; 3 stars on its own Gitea, `git.gensokyo.uk/rosa/hakurei`).

- **NixOS module:** `environment.hakurei` (`nixos.nix`, 407 lines), at the repo
  root through v0.4.5 (2026-06-24). Its README there: "NixOS Module
  (deprecated) … in maintenance mode and will be removed once planterette is
  feature-complete". `6d55ee53` (2026-07-07) moved it to `test/` ("too much
  clutter") and dropped the README section; v0.4.9 (2026-10-19) onwards has no
  `.nix` files. Not in our locked nixpkgs. No maintained successor found on its Gitea
  or GitHub.
- **Coverage at v0.4.5:** network, GPU only (binds `/dev/dri`) or all devices,
  D-Bus filter for both buses, extra paths, Wayland security context, syscall
  filter, one Unix user per app. No Flathub import.
- **File chooser:** the document portal does not work across users (author,
  issue #2); apps share files through `sharefs`, a folder like Android's
  /sdcard. Issue #21 calls xdg-desktop-portal "fundamentally incompatible with
  UID isolation".
- Needs a setuid-root helper (`cmd/hsu`).

## Apps

On Flathub: Slack, Zoom, Jan, OBS, mpv, Proton VPN, Loupe, and the apps main
already takes from there. Not there: Folio, fluxcast, zmk-studio.

## Not checked

- Slack and Zoom as Flatpaks under niri with main's global overrides (which
  deny network, X11 and the Secret Service); each needs overrides of its own.
- Flatpak cannot grant only cameras: V4L2 needs `--device=all`.

## Wayland security context without Flatpak

- bubblewrap: not planned; a maintainer says it belongs in a larger component
  such as Flatpak (containers/bubblewrap#736).
- nix-bwrapper and nixpak: no issue or PR about it found (searched 2026-12-29).
- way-secure (ISC, 170 lines of Rust): v0.2.1 (2026-12-20) includes the fix
  "Fix flaky socket" (`e8d40c8`) that v0.2.0 lacked. nixpkgs PR #605708
  (2026-12-21) adds it and is open.
- Similar tools found (wlsctx, wl-secure-launch, wsexec) have 0 stars or are a
  gist.
