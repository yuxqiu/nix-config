# App compartmentalization in public Nix configurations

Research date: 2026-11-27. The question: do mature public Nix configurations stop one app from reaching another app's data or the user's secrets, and if so, how? "Compartmentalization" here means any of: bubblewrap wrappers (nixpak, nix-bwrapper, hand-rolled bwrap), firejail, Flatpak, Landlock wrappers, systemd user-unit hardening, a separate uid per app, containers, VMs, and sandboxes for AI agents or package installs. This note is about **what real configs do**. For how each tool works and the threat model, see `2026-11-25-default-app-sandboxing.md`. For AppArmor, see `2026-11-26-apparmor-in-nixos-configs.md`; it is out of scope here. nixpkgs is pinned at `619c39f` (2026-11-22). Every config link below is pinned to the commit inspected on 2026-11-27.

**Bottom line: most popular configs compartmentalize nothing. The few that do pick a handful of high-exposure GUI apps, or the AI coding agent. Nobody sandboxes the terminal, the shell or the editor by default, with one exception.** Of the eight configs from `2026-10-21-nix-configs.md`, only ryan4yin isolates desktop apps (22 nixpak wrappers). EmergentMind runs its AI agents in microVMs, and Mic92 runs one AI assistant under bwrap. The rest use nothing, or Flatpak as a package source.

The approaches that show up, from most to least common in maintained configs:

- **Per-app bubblewrap wrappers through nixpak.**
  - ryan4yin (about 2.1k stars) wraps 22 apps: browsers, chat, Zoom, OBS and game launchers. Its README lists every grant and a long "Limits" section.
  - anotherhadi/nixy (about 570 stars) wraps 22 GUI, TUI and CLI tools with a patched nixpak, including Claude Code and OpenCode.
  - schizofox (a Firefox module, about 290 stars) turns nixpak on **by default**.
- **AI-agent sandboxes**, the fastest-growing group in 2026:
  - Fence (bwrap plus Landlock): wimpysworld.
  - nono: bobvanderlinden.
  - landrun-nix: srid.
  - jail.nix: jailed-agents and about 100 small repos.
  - Hand-rolled bwrap: Mic92, azuwis.
  - microVMs: EmergentMind, natsukium, maxhbr.

  wimpysworld's own README calls its setup "an accident guard, not hostile-agent containment".
- **Flatpak.** It is very common (about 5,800 files enable it), but mostly as a package source for Zoom, Signal or emulators. Only about 40 repos tighten Flatpak permissions with overrides, and none of them has 100 stars. danieldk moved Obsidian, Signal, Slack and Proton Mail **from nixpak to Flatpak** because portals needed a newer `.flatpak-info`.
- **firejail `wrappedBinaries`.** It appears in large but old-style configs (XNM1, about 950 stars). Several of these are bypassed: XNM1 installs the same apps unwrapped in the per-user profile, which comes first on `PATH`. librephoenix (about 1k stars) has the module switched off on every host.
- **Default-on sandboxing of every program.** Found in exactly one config: colinsane's nix-files. Its own sandboxer, `bunpen`, wraps every `sane.program` unless told otherwise. 46 programs opt out, among them the shell, the terminal and the portals.
- **VMs per app or per domain.** Ghaf (TII) is the only maintained org project: browser, business, comms, media and Flatpak app VMs, with GUI, net and audio service VMs and waypipe over vsock. NoX (a Qubes-like NixOS on Xen, 0 stars) and anonix (a Tor workstation microVM) are young experiments. Spectrum OS does VM-per-app with Landlock (from the AppArmor note).
- **Separate uid per app (hakurei).** No GitHub-hosted config imports it (searches in "Counts").

## Real configurations: desktop apps

Found with GitHub code search (queries in "Counts"), by reading the configs from `2026-10-21-nix-configs.md`, and by shallow clones of every repo with 40 or more stars in the result sets. Stars and dates come from the GitHub API on 2026-11-27. "Last activity" is the last commit to the sandboxing file.

| Config | Stars | What it isolates, and how | Deliberately left open | Last activity | Link |
|---|---|---|---|---|---|
| **ryan4yin/nix-config** | 2,126 | **nixpak** wrappers for 22 apps, placed under `pkgs.nixpaks`: Firefox, Chromium, Chrome, Brave, Edge, Telegram, QQ, WeChat, Zoom, Remmina, OBS, Blender, Krita, MuseScore, mpv, imv, Foliate, Bambu Studio, OrcaSlicer, Steam, Heroic, umu. Shared policy: cleared environment, filtered session bus, private `/dev/shm` and `/tmp`, no host home, no SSH agent, no system bus, pasta-isolated loopback for everything except Firefox and Chromium. Game launchers see only `~/Gaming`, mounted as `$HOME`. FIDO2 is passed through via udev hard links into `/dev/fido-hidraw`. | "The installed agent CLIs run as the normal user, not inside a repository-defined OS sandbox." GPU stays exposed. PulseAudio allows recording. X11 apps share display trust. Remmina gets the SSH agent. The browser profile is readable by the browser ("nixpak isolates them from other apps, not from browser compromise"). | 2026-11-14 | [nixpaks/default.nix](https://github.com/ryan4yin/nix-config/blob/fa6cded1daeaee40c3a405e5b4f8cb5e038be7b3/hardening/nixpaks/default.nix), [README "App permissions" / "Limits"](https://github.com/ryan4yin/nix-config/blob/fa6cded1daeaee40c3a405e5b4f8cb5e038be7b3/hardening/README.md#L30), [SECURITY.md#L322-L330](https://github.com/ryan4yin/nix-config/blob/fa6cded1daeaee40c3a405e5b4f8cb5e038be7b3/docs/SECURITY.md#L322-L330) |
| **anotherhadi/nixy** | 567 | `mkSandbox`, a **patched nixpak**, wraps 22 programs: Signal, Obsidian, Thunar, VLC, imv, OnlyOffice, Pinta, TickTick, ProtonVPN, Filen, Claude Code, OpenCode, kimi-code, tldr, chafa, imagemagick and others. Network and D-Bus are opt-in per app. It hides `~/.ssh`, `~/.gnupg`, keyrings, sops, gh, `.mozilla`, NSS and the password store from every sandbox, even when `$HOME` is bound. Claude Code sees only the git toplevel it was started in, and the wrapper refuses to start in `/` or `$HOME`. | The Helium browser, kitty and Steam are not wrapped. A TODO notes that `sockets.wayland` exposes privileged protocols (screencopy, virtual-keyboard). Thunar gets the whole home. | 2026-11-26 | [lib/sandbox.nix#L59-L90](https://github.com/anotherhadi/nixy/blob/10ecf2eb7b7d60facffca39706d8a5c254b0bb57/modules/lib/sandbox.nix#L59-L90), [claude-code.nix](https://github.com/anotherhadi/nixy/blob/10ecf2eb7b7d60facffca39706d8a5c254b0bb57/modules/programs/dev/claude-code.nix) |
| **schizofox** (Firefox HM module) | 294 | `security.sandbox.enable` **defaults to true** and runs Firefox under nixpak with network, GPU, fonts, the Wayland socket, pulse, `doc` and `dconf`, plus `~/.mozilla`. It has a VM test for the sandboxed build. | X11 socket and Xauthority are bound when set. Home is not bound. | 2026-09-24 | [options/security.nix#L271-L277](https://github.com/schizofox/schizofox/blob/5bbc3bbad199a1a128359aa1dc684e0085c64268/flake/lib/schizofox/options/security.nix#L271-L277), [generated.nix#L110-L145](https://github.com/schizofox/schizofox/blob/5bbc3bbad199a1a128359aa1dc684e0085c64268/flake/pkgs/schizofox/generated.nix#L110-L145) |
| **colinsane/nix-files** (own forge) | – | **Default-on.** `sane.sandbox.enable` defaults to true, and `sandbox.method` defaults to `"bunpen"`, the author's own namespace and Landlock sandboxer written in Hare. `sane.sandbox.strict = "warn"` warns for any program without explicit sandbox settings. Per-program options include `net` (`null` means no network; also `vpn`, `private-lo`), `whitelistWayland`, `extraHomePaths` and D-Bus allowlists. 242 of 334 program directories set sandbox options. | 46 `sandbox.enable = false` entries: zsh ("i could at least sandbox the prompt"), alacritty, xdg-desktop-portal, xdg-terminal-exec, pipewire, gdb, login tools. Another 31 carry `sandbox.method = null; # TODO: sandbox`. | 2026-11-27 | [modules/programs/default.nix#L330-L360, #L1088-L1101](https://git.uninsane.org/colin/nix-files/src/commit/ec0c778f6f86e21bc83afdac01ecd0bef9ae21cc/modules/programs/default.nix), [bunpen](https://git.uninsane.org/colin/nix-files/src/commit/ec0c778f6f86e21bc83afdac01ecd0bef9ae21cc/pkgs/by-name/bunpen) |
| **yutkat/dotfiles** | 1,002 | Neovim runs under **firejail** (`snvim`), with seccomp, `caps.drop all`, its own netns on an uplink-less bridge, and egress only through a hostname-allowlist tinyproxy that sends a desktop alert on each denial. Secret paths (`~/.ssh`, `~/.gnupg`, `~/.aws`, gh, cargo and npm credentials, …) are blacklisted. The list is generated from the Claude Code sandbox deny list in `settings.json`, so one list feeds both. firejail is patched, including its netfilter paths, to work on NixOS. | "HOME is read-write by default … a hijacked plugin can now modify files in HOME (persistence), but the egress wall still blocks exfil." Agent state dirs stay readable. | 2026-11-26 | [nvim.profile#L12-L21](https://github.com/yutkat/dotfiles/blob/c8b317385b60f56b33fd34487185d124c3554972/.config/firejail/nvim.profile#L12-L21), [security.nix](https://github.com/yutkat/dotfiles/blob/c8b317385b60f56b33fd34487185d124c3554972/home-manager/security.nix), [nvim-sandbox.nix](https://github.com/yutkat/dotfiles/blob/c8b317385b60f56b33fd34487185d124c3554972/nixos/modules/nvim-sandbox.nix) |
| **XNM1/linux-nixos-hyprland-config-dotfiles** | 948 | `programs.firejail.wrappedBinaries` with the stock firejail profiles for mpv, imv, zathura, Discord, Slack, Telegram, Brave, qutebrowser, Thunar and VSCodium. | **Mostly bypassed (reading of the source):** Discord, Telegram, VSCodium and Brave are also in `users.users.<name>.packages` ([users.nix#L13-L16](https://github.com/XNM1/linux-nixos-hyprland-config-dotfiles/blob/9518598180b4b36fd3bdd964dc83331ba0c208e5/nixos/users.nix#L13-L16)). NixOS puts `/etc/profiles/per-user/$USER` ahead of `/run/current-system/sw` on `PATH` ([users-groups.nix#L976-L981](https://github.com/NixOS/nixpkgs/blob/619c39f6eac5d1ed6b8f073a9414baf7034b2356/nixos/modules/config/users-groups.nix#L976-L981), [environment.nix#L21-L24](https://github.com/NixOS/nixpkgs/blob/619c39f6eac5d1ed6b8f073a9414baf7034b2356/nixos/modules/programs/environment.nix#L21-L24)), so `brave` resolves to the unwrapped binary. mpv is in `systemPackages` next to its wrapper; which copy wins in that `ignoreCollisions` buildEnv is [unverified]. No `desktop =` entries are set. | 2026-01-31 | [security-services.nix#L54-L96](https://github.com/XNM1/linux-nixos-hyprland-config-dotfiles/blob/9518598180b4b36fd3bdd964dc83331ba0c208e5/nixos/security-services.nix#L54-L96) |
| bydmiller/nixos-configs | 71 | firejail `wrappedBinaries` for Thunderbird, Spotify, mpv, imv and zathura on the workstation role. Imports nixpak, but no wrapper was found. | Browser, terminal. | 2024-08-15 | [firejail.nix](https://github.com/bydmiller/nixos-configs/blob/d725da4f008c5897a6dc1454a5ddf30f25ef92c0/modules/roles/workstation/programs/firejail.nix) |
| Baitinq/nixos-config, QuackHack-McBlindy/dotfiles | 225, 134 | firejail for Discord (Baitinq). Firefox through firejail, plus a `firejail --net=tornet` Tor shell (QuackHack). | Everything else. | 2026-09-02, 2026-11-20 | [Baitinq configuration.nix#L256-L262](https://github.com/Baitinq/nixos-config/blob/af8c8baac5bfb62499b281d14722deb5354cce9d/hosts/configuration.nix#L256-L262), [QuackHack firefox.nix#L619-L625](https://github.com/QuackHack-McBlindy/dotfiles/blob/bdf66afcddf73a5afb19616b65e222d60c3e4b52/modules/programs/firefox.nix#L619-L625) |
| danieldk/nix-home | 47 | Obsidian, Proton Mail, Signal and Slack via **Flatpak** "because I want them sandboxed". It moved off its nixpak overlay because portals started requiring the dynamic `instance-id` part of `.flatpak-info`. nixpak added instance metadata on 2025-07-12 ([fe498d0](https://github.com/nixpak/nixpak/commit/fe498d0); [flatpak.go#L32](https://github.com/nixpak/nixpak/blob/de35dcd3478c078d6a679031f002b18c7d2d532f/launcher/flatpak.go#L32)); danieldk pinned an older off-main commit, switched on 2025-07-15 ([6b8ec62](https://github.com/danieldk/nix-home/commit/6b8ec62)), and never switched back. | Chrome and Vivaldi from nixpkgs, unsandboxed. | 2026-02-02 | [base-desktop.nix#L4-L19](https://github.com/danieldk/nix-home/blob/4e246cd095d31fbddcf6ffad9d90dcd74a91a051/home/cfg/base-desktop.nix#L4-L19) |
| keenanweaver/nix-config | 97 | Flatpak overrides per emulator, such as `"!home"` plus one ROM directory. The intent is to scope file access. | Global override only adds Discord IPC. PCSX2 gets `host`. | 2026-11-18 | [flatpaks.nix#L28-L67](https://github.com/keenanweaver/nix-config/blob/ff4cae8384b2a6351adbf9137610099c241e478c/modules/profiles/gaming/flatpaks.nix#L28-L67) |
| oxalica, FlafyDev, nix-bwrapper users | 46, 188, small | Game launchers only: oxalica's hand-rolled `prismlauncher-bwrap`, FlafyDev's nixpak `bubble-wrap-game`, and nix-bwrapper for Lutris and Prism Launcher (nukdokplex, bitbloxhub). | Everything else. | 2026-10-15, 2026-04-19 | [prismlauncher-bwrap.nix](https://github.com/oxalica/nixos-config/blob/8aa8f567f6231da28566621c4183a4b02c18ad9d/pkgs/prismlauncher-bwrap.nix), [bubble-wrap-game.nix](https://github.com/FlafyDev/nixos-config/blob/405b91cef2b2f476d08b6dc0080841ae741b325b/modules/misc/games/bubble-wrap-game.nix) |

## Real configurations: AI agents and dev shells

| Config | Stars | Mechanism and scope | Left open / author's caveat | Last activity | Link |
|---|---|---|---|---|---|
| **wimpysworld/nix-config** | 734 | **Fence** (bwrap mount masks plus Landlock plus a command deny list; upstream [Use-Tusk/fence](https://github.com/Use-Tusk/fence), about 1k stars) wraps `claude-fenced`, `codex-fenced`, `opencode-fenced`, `pi-fenced` and `agy-fenced`. It masks secrets with `denyRead`, uses a private `/tmp`, exposes devices minimally, and gives a per-launch Wayland socket without the session bus. `direnv` runs inside the sandbox, so `.envrc` never runs on the host. | "The filesystem root is readable, except for explicit `denyRead` masks"; network unrestricted. "Use Fence to catch mistakes, not as a security boundary against hostile code or prompt injection." The plain `claude`/`codex` commands stay unfenced. 91 commits to the fence directory between 2026-05-19 and 2026-11-27. | 2026-11-27 | [fence/README.md#L17-L58](https://github.com/wimpysworld/nix-config/blob/4a2eec6b5d97baaacc9045c78fcabdc00c4a452c/home-manager/_mixins/agentic/fence/README.md#L17-L58), [fence/default.nix](https://github.com/wimpysworld/nix-config/blob/4a2eec6b5d97baaacc9045c78fcabdc00c4a452c/home-manager/_mixins/agentic/fence/default.nix) |
| **EmergentMind/nix-config** | 660 | **microvm.nix** VMs for agent sessions, "network segregated, auto-starting" (TODO item 9, done 2026-07-27). VMs sit on a `vbr-microvms` bridge, optionally routed through a VPN. API tokens are copied by sops into a per-VM tmpfs that the guest sees as `/run/secrets`. | The host's `/nix/store` is shared read-only: "any soft secrets inside the store get leaked to the microvm". Disk images persist between runs. | 2026-08-26 | [microvms/README.md#L79-L96](https://github.com/EmergentMind/nix-config/blob/75b4b0d3bd28d033de85c0fa5b28f0458c25b246/microvms/README.md#L79-L96), [microvms/agents.nix](https://github.com/EmergentMind/nix-config/blob/75b4b0d3bd28d033de85c0fa5b28f0458c25b246/modules/hosts/nixos/microvms/agents.nix) |
| natsukium/dotfiles | 106 | The `hermes-agent` Matrix bot runs in a microVM with SLIRP networking, a loopback-only SSH forward, credentials via SMBIOS, and only `/nix/store` plus one org-notes directory shared over virtiofs. | Server agent, not interactive coding. | 2026-09-23 | [hermes-agent/guest.nix#L15-L60](https://github.com/natsukium/dotfiles/blob/5598501f8ea1bf30b699ff4a4432ae6da8d8e986/systems/nixos/services/hermes-agent/guest.nix#L15-L60) |
| **Mic92/dotfiles** | 794 | `pim`, a pi-based mail, calendar and contacts assistant, runs under **bwrap**. It binds `/nix/store`, `/etc`, `/run`, listed mail and calendar dirs read-write, and config dirs read-only, with `--share-net`. | Binds the whole `$XDG_RUNTIME_DIR` read-write (L179-L182), which includes the session bus, the agent sockets and the rbw socket. By the sandboxing note, the session bus alone is an escape through `systemd1`. Silently falls back to `run_unsandboxed` when `bwrap` is missing (L298-L304). Coding agents are not sandboxed. | 2026-04-10 | [pim.py#L56-L254](https://github.com/Mic92/dotfiles/blob/b3e5adcb17da5437ff9907a5a3494b407da0659e/pkgs/pim/pim.py#L56-L254) |
| srid/nixos-config | 589 | `landrunApps.claude` (landrun-nix, now [srid/sandnix](https://github.com/srid/sandnix)) with rw access to `.` and Claude's state, network on. | It is a flake app, not the installed `claude`; it runs only when invoked explicitly. | 2026-03-06 | [claude-sandboxed.nix](https://github.com/srid/nixos-config/blob/934c8ca99fe5c5899b16b1879bc7161c39a08951/modules/flake-parts/claude-sandboxed.nix) |
| bobvanderlinden/nixos-config | 64 | `pi` replaced by a **nono** (Landlock) launcher: writable project, read-only ancestor `AGENTS.md` and skills, `af_unix_mediation = "pathname"`. Refuses to start in `/` or `$HOME`. Carries a patched Determinate Nix because Nix opens `/` under Landlock. | Profile includes rootless Docker and the 1Password CLI. Docker socket access probably lets the agent mount host paths through a container (my reading, not tested). | 2026-11-02 | [nono/default.nix](https://github.com/bobvanderlinden/nixos-config/blob/628ee326d2c7c52091f0a22fa93a40139e0f31a1/home/modules/nono/default.nix) |
| arianvp/nixos-stuff | 42 | Claude Code's built-in sandbox config with `denyRead = [ "~/" "/nix/var/nix" ]`… | …but `enabled = false`: "Disabled until bwrap stops failing with EROFS when masking .claude/settings.json in worktrees". | 2026-11-27 | [claude-code/default.nix#L115-L130](https://github.com/arianvp/nixos-stuff/blob/459b076b91ae189fa03d01ed596164908414a5d5/modules/home/claude-code/default.nix#L115-L130) |
| maxhbr/myconfig | 41 | `mysbx`, the author's own per-repo agent sandbox with nono, podman-gVisor and microVM (cloud-hypervisor/qemu) backends and a per-run egress broker. | – | 2026-11-26 | [mysbx/README.md](https://github.com/maxhbr/myconfig/blob/1289bbfabe94f7fc87ece73eeaa3fa70a8daaad3/mysbx/README.md) |
| andersonjoseph/jailed-agents; DavHau/sbox; azuwis `pen` | 138, 71, 62 | Libraries rather than configs. jailed-agents wraps claude-code, codex, opencode and others with [jail.nix](https://git.sr.ht/~alexdavid/jail.nix) (bwrap): "no access to your home directory, SSH keys". sbox gives a bwrap shell plus pasta that keeps "your shell, your tools, your history". pen is bwrap plus tinyproxy, with `.git/hooks` and `.git/config` bound read-only. | sbox deliberately brings the user's environment along. | 2026-11-26, 2026-10-08, 2026-11-23 | [jailed-agents README](https://github.com/andersonjoseph/jailed-agents/blob/fc34e267597c8e25b73b7d6674b74a0a835c4e14/README.md), [sbox README](https://github.com/DavHau/sbox/blob/b0652b3249cf7db364a386c21a3393ec23ab0350/README.md), [pen](https://github.com/azuwis/nix-config/blob/e4613b32c6741a00812d24df7c3d5ac400c157a8/pkgs/by-name/pe/pen/package.nix) |

## VM- and domain-based setups

| Project | Stars | What runs where | Link |
|---|---|---|---|
| **Ghaf** (tiiuae) | 89 | Reference app VMs: `chromium`, `google-chrome`, `business` (Chrome with a trusted-browser wrapper, Outlook and Teams web apps, VPN client), `comms` (Element, Slack, Zoom web apps), `media`, `flatpak` (COSMIC Store, Flatpak inside a VM), `gala`. GUI, net, audio and admin are separate system VMs. App windows reach the GUI VM through waypipe over vsock (`--no-gpu`). | [appvms/ @daf6944](https://github.com/tiiuae/ghaf/tree/daf6944ec57fd5b7fd95ea4fa189f9c15832cc9f/modules/reference/appvms), [waypipe.nix](https://github.com/tiiuae/ghaf/blob/daf6944ec57fd5b7fd95ea4fa189f9c15832cc9f/modules/microvm/common/waypipe.nix) |
| Spectrum OS | – | VM per app; cloud-hypervisor runs with Landlock. Already checked in the AppArmor note (`main` @`77d2389`). | [spectrum-os.org](https://spectrum-os.org/) |
| NoX (23b00t) | 0 | "Qubes-like NixOS on Xen": dom0 without network, driver domains for net and USB, apps in guests with roles. Status: "early". | [README @1e22e3f](https://github.com/23b00t/NoX/blob/1e22e3fca2a921ee6d1273e3ceb8dc77695b2af1/README.md) |
| anonix (lanathlor) | 14 | "Apps run in a workstation microVM" behind a Tor/WireGuard gateway host. Self-described experiment with "no independent security review". | [README#L38 @03c1f44](https://github.com/lanathlor/anonix/blob/03c1f44a5e43ef7b7e92f8298d8ca16960332998/README.md#L38) |

microvm.nix itself is common (796 files mention `microvm.vms`), but in the configs inspected (ryan4yin, oddlama, Swarsel, chvp, colemickens, FlafyDev) the VMs run **services**: k3s nodes, Forgejo, AdGuard, CI runners, a Tailscale node. They do not run desktop apps. Only 45 files mention `microvm.vms` together with `graphics`.

## Checked and not using compartmentalization

Grepped full shallow clones for `nixpak|firejail|bwrap|bubblewrap|landrun|landlock|microvm|hakurei|flatpak|ProtectHome|systemd-run|distrobox|jail.nix|sandbox`, then read the hits.

- **mitchellh/nixos-config** (3,135 stars). `services.flatpak.enable` "I don't use any flatpak apps" ([vm-shared.nix#L139-L141](https://github.com/mitchellh/nixos-config/blob/584a4f2deb15dc2b6eaf7cde03490edb10a7d07b/machines/vm-shared.nix#L139-L141)). The whole NixOS install is a VM guest on a macOS host, so the dev environment is separated from the host, but nothing is isolated inside it.
- **hlissner/dotfiles** (1,955). Flatpak `ensure` list for Bambu Studio, Zoom and Signal, with no overrides ([udon/default.nix#L63-L69](https://github.com/hlissner/dotfiles/blob/21379f94269e7e23f8b81ff952cb9aba5678a291/hosts/udon/default.nix#L63-L69)). Flatpak as a package source.
- **Misterio77/Foundry** (1,354). `distrobox` as a "Nice escape hatch" ([cli/default.nix#L26](https://github.com/Misterio77/Foundry/blob/b5cec2c08c7f6ea4ab6d355f0d42a4a6b60ba30f/home/gabriel/features/cli/default.nix#L26)): compatibility, not isolation. `ProtectHome` only on system services.
- **fufexan/dotfiles** (1,159) @`fb851ea`. No hits.
- **gvolpe/nix-config** (1,125). `firejail` is only in `systemPackages`; no wrappers ([configuration.nix#L45](https://github.com/gvolpe/nix-config/blob/1511b461de8e2a48ff63a7e4b7c2627f1a807b1c/system/configuration.nix#L45)).
- **max-baz/dotfiles** (1,087). Installs `nono` as a package ([packages.nix#L32](https://github.com/max-baz/dotfiles/blob/05ca0a17135bd16fbb56e292ce443221412eb785/modules/common/home/packages.nix#L32)), with no wrapper or config in Nix.
- **librephoenix/nixos-config** (1,044). Has a firejail module for Brave, Discord, Prism Launcher and Steam, but every host sets `firejail.enable = false; # TODO setup firejail profiles` ([zenith#L36](https://github.com/librephoenix/nixos-config/blob/7b11edde495b58a981999e1714aae17d35c7b4f9/hosts/zenith/configuration.nix#L36)). The custom `prismlauncher.profile` it references does not exist in the repo.
- **sioodmy/nixus** (923). Launches apps with `systemd-run --user --scope` ([quickshell/package.nix#L61](https://github.com/sioodmy/nixus/blob/a2d354624eef13e5d8f35694ce76c682d377665f/user/quickshell/package.nix#L61)). That gives cgroup placement only, because scopes cannot take sandbox properties (sandboxing note).
- **joshsymonds/nix-config** (837). nix-flatpak for Zoom, because "the official client's nixpkgs build can't keep up with portal/screencast quirks" ([flake.nix#L97-L104](https://github.com/joshsymonds/nix-config/blob/f7c9b7af1aef1dc4227826705e488e32177b0d08/flake.nix#L97-L104)). Compatibility, not isolation.
- **notusknot/dotfiles-nix** (616). No hits; last commit 2022-07-26.
- **isabelroses/dotfiles** (457). `services.flatpak.enable = false` ([flatpak.nix#L11](https://github.com/isabelroses/dotfiles/blob/5e47c4bc0f00dc53e17aa2c7e9515881f63f920f/modules/nixos/system/flatpak.nix#L11)). `ProtectHome` only on the *arr services.
- **NobbZ/nixos-config** (271). Flatpak enabled on one host without packages ([mimas.nix#L105-L107](https://github.com/NobbZ/nixos-config/blob/4db6ccf5e83cf7d34acfc32a255782eb792a3dc0/nixos/configurations/mimas.nix#L105-L107)), plus `chromiumSuidSandbox`.
- khaneliman/khanelinix (345), thiagokokada (123), TLATER (232), xddxdd (143), lucasew (85), colonelpanic8 (222). Flatpak as a package source, FHS bubblewrap environments for compatibility (`buildFHSEnv`, which binds the host home), or nothing.
- **viperML/dotfiles** could not be checked: `repos/viperML/dotfiles` returns 404, and the account lists only a `nixpkgs` fork.

`buildFHSEnv` and `steam-run` use bwrap but bind the host home and `/run`. They are compatibility layers, and they account for much of the raw `bwrap` search count.

## Counts

GitHub code search, 2026-11-27 (`gh api search/code`, `total_count`). Counts are approximate and mostly exclude forks. Only the first 300 results of a query can be paged, so the repo columns describe that sample. "Non-vendored" drops paths under `nixos/modules/` or `pkgs/<category>/`. "≥100★" counts sampled repos with at least 100 stars.

| Query | Files | Repos in sample (non-vendored) | ≥100★ in sample |
|---|---|---|---|
| `"services.flatpak.enable" language:Nix -repo:NixOS/nixpkgs` | 5,760 | 293 (284) | 3 |
| `"nix-flatpak" language:Nix` | 2,692 | 250 | 9 |
| `"services.flatpak.packages" language:Nix` | 1,164 | 204 (200) | 7 |
| `"declarative-flatpak" language:Nix` | 124 | 82 | 2 |
| `flatpak overrides "Session Bus Policy" language:Nix` | 47 | 40 (39) | 0 |
| `flatpak overrides "!home" language:Nix` | 29 | 27 | 0 |
| `nixpak language:Nix -repo:nixpak/nixpak` | 686 | 81 | 6 |
| `mkNixPak language:Nix` | 280 | 80 | 5 |
| `"nix-bwrapper" language:Nix` | 44 | 13 | 1 (the project itself) |
| `"programs.firejail" language:Nix -repo:NixOS/nixpkgs` | 442 | 255 (232) | 6 |
| `wrappedBinaries language:Nix -repo:NixOS/nixpkgs` | 330 | 226 (203) | 6 |
| `"programs.firejail.wrappedBinaries" language:Nix -repo:NixOS/nixpkgs` | 76 | 52 | 1 |
| `landrun language:Nix -repo:NixOS/nixpkgs` | 98 | 62 (52) | 3 |
| `"jail-nix" language:Nix` | 221 | 97 | 3 |
| `nono sandbox language:Nix` | 353 | 147 (141) | 10 (mostly package sets) |
| `claude bwrap language:Nix` | 526 | 238 (236) | 11 |
| `ProtectHome "systemd.user.services" language:Nix -repo:NixOS/nixpkgs` | 510 | 240 (227) | 9 |
| `"microvm.vms" language:Nix` | 796 | 153 (152) | 13 |
| `"microvm.vms" graphics language:Nix` | 45 | 27 (26) | 2 |
| `bwrap language:Nix -repo:NixOS/nixpkgs` | 3,808 | 182 in first 238 | – (dominated by `buildFHSEnv`/package recipes) |
| `"environment.hakurei"`, `"environment.fortify"`, `git.gensokyo.uk`, `"security/fortify"` (all `language:Nix`) | 0 each | – | – |
| `"sane-sandboxed"` (any language) | 4 | 1 (an old fork of colinsane) | – |

Notes on reading these:

- `ProtectHome` in a user-unit file mostly hardens **daemons**. A sample of hits gave llama-cpp, STT servers, a gyro daemon and an idle daemon, not GUI apps.
- The 300-result sample for `wrappedBinaries` includes non-firejail wrapper modules.
- Flatpak overrides that remove permissions (`!home`, bus policies) show up in about 40 small repos, against thousands that only enable Flatpak.

## Who reports what

- **Breakage and maintenance reports:**
  - ryan4yin's "Limits" section (L115 on) lists what the sandboxes break or cannot do:
    - Firefox camera and screen sharing are off, because Firefox does not use the Camera/ScreenCast portals.
    - Steam Input cannot create virtual gamepads (no `/dev/uinput`).
    - GameMode and the portal file chooser do not work in the game layer.
    - FIDO2 hotplug needs udev hard links and a reboot or manual `tmpfiles` run after the first deploy.
    - Remote Play does not work under pasta.
  - anotherhadi patches nixpak in four places:
    - TUI apps got `SIGTTOU` because the launcher ran bwrap in a background process group.
    - A `--tmpfs` over a missing path failed under a read-only `$HOME`.
    - Copied scripts lost their exec bit.
    - NixOS's `/etc/hosts` symlink broke the network file binds ([sandbox.nix#L4-L50](https://github.com/anotherhadi/nixy/blob/10ecf2eb7b7d60facffca39706d8a5c254b0bb57/modules/lib/sandbox.nix#L4-L50)).
  - danieldk: nixpak fell behind portal requirements, so the apps moved to Flatpak.
  - arianvp: Claude Code's bwrap sandbox fails with EROFS in git worktrees, so it is disabled.
  - bobvanderlinden: Nix 2.35 opens `/` during impure evaluation, which Landlock denies, so Nix is patched ([flake.nix#L200-L207](https://github.com/bobvanderlinden/nixos-config/blob/628ee326d2c7c52091f0a22fa93a40139e0f31a1/flake.nix#L200-L207)).
  - wimpysworld hit the same problem and grants `/` read in Fence instead. It also fixed a `/run/user` entry that "blanks the whole tree" of `/run` ([8bd44d5](https://github.com/wimpysworld/nix-config/commit/8bd44d5)).
  - yutkat patches firejail (dumpable check, hard-coded `/usr/bin/bwrap` and `/sbin/iptables`).
  - colinsane has dozens of `# TODO: sandbox` opt-outs, and a Firefox note that the sandbox "breaks … for pkgsMusl.firefox, for unknown reasons".
  - nixpkgs has 7 open firejail issues, among them hard-coded netfilter paths ([#417544](https://github.com/NixOS/nixpkgs/issues/417544)) and the `wrappedBinaries` ergonomics ([#266014](https://github.com/NixOS/nixpkgs/issues/266014)).
- **Working reports:**
  - ryan4yin: "Interactive validation passed for Firefox, Chrome, Chromium, Brave Origin, Edge, QQ, Telegram and Zoom", with WeChat pending ([SECURITY.md](https://github.com/ryan4yin/nix-config/blob/fa6cded1daeaee40c3a405e5b4f8cb5e038be7b3/docs/SECURITY.md#L358-L362)).
  - schizofox runs a NixOS VM test of the sandboxed Firefox.
  - EmergentMind marked the agent microVMs done on 2026-07-27.
  - wimpysworld has used Fence daily for six months, judging by its commit history.

## What this repo already does

- `modules/desktop/flatpak.nix` (cedrus) sets global Flatpak overrides:
  - Sockets: Wayland only, no X11, PC/SC, CUPS, SSH agent or GPG agent.
  - No network and no IPC, except carburetor.
  - `/nix/store` read-only.
  - Session-bus `none` for `org.freedesktop.Flatpak`, `PermissionStore` and `org.freedesktop.secrets`.
  - System-bus `none` for UPower and UDisks2.

  It does not set a global `!home`, so each app's own manifest still decides home access.
- `modules/dev/ai/fence.nix` (cedrus) installs Fence with the `code-relaxed` template, plus `/nix/store` read and the coreutils `chroot` exception. It is used by invoking `fence <cmd>`. No agent is wrapped by default.
- `modules/dev/ai/agents/codex.nix` adds `bubblewrap` next to Codex. Presumably this is for Codex's built-in Linux sandbox [unverified: the file has no comment saying so].
- `ProtectHome` appears only on the `bt-proximity-lock` system service. No user app is hardened through systemd.

This matches the common pattern: Flatpak with tightened overrides (which puts this repo among the roughly 40 repos found doing that) and an opt-in agent wrapper.

## Implications for a NixOS desktop

- No mature config sandboxes everything. The realistic target is the pattern ryan4yin and anotherhadi follow:
  - One shared base policy: no home, filtered bus, secrets hidden by path.
  - Small per-app grant lists, kept in one documented table.
  - A written "Limits" list.

  The cost is visible in their repos: patches to nixpak, udev plumbing for devices, and features turned off.
- A wrapper only confines if it is the **only** way to start the app. firejail `wrappedBinaries` and nixpak packages are both bypassed by an unwrapped copy that comes earlier on `PATH` (per-user profile, home-manager profile) or by a `.desktop` file that names the store path. ryan4yin avoids this by putting the wrapped apps in `pkgs.nixpaks` and installing only those. Checking that the unwrapped package is not also installed is the cheap test.
- Binding all of `$XDG_RUNTIME_DIR` (Mic92's pim), or keeping the session bus, makes a file sandbox escapable (sandboxing note, "Escape hatches"). Fence and nixpak pass a single Wayland socket and a filtered bus instead.
- For AI agents, the maintained configs split two ways:
  - Accident guards with a readable root and full network: Fence in wimpysworld, and this repo's `code-relaxed`.
  - Real boundaries: a microVM with only the project and per-VM secrets (EmergentMind), or a nixpak or bwrap jail that sees only the git toplevel (anotherhadi, jailed-agents).

  Pick deliberately, and do not describe the first kind as a security boundary.
- Flatpak with restrictive global overrides is low effort and already in place here. Adding `!home` globally, then granting per app, is what the few strict configs do (keenanweaver per app). danieldk's move shows that Flatpak is the lower-maintenance path when nixpak and the portals disagree.

## Unverified in this note

- Which binary wins when a firejail wrapper and the unwrapped package are both in `systemPackages` (XNM1's mpv). `system-path` uses `ignoreCollisions = true`, but the precedence was not tested.
- That XNM1's `.desktop` launchers resolve the unwrapped Brave, Discord, Telegram and VSCodium. This follows from `PATH` order only if the desktop files use bare command names, which was not checked per package.
- That bobvanderlinden's rootless Docker grant allows escaping nono. This is inferred from Docker's design, not tested.
- Why this repo installs `bubblewrap` alongside Codex.
- The contents of Grimmauld's and other non-GitHub configs, and of any hakurei users outside GitHub. Code search covers only GitHub default branches.
