# Confined dev shells for `nix develop`: Landlock, interface, reuse

Question (owner, 2026-12-05): a project's `flake.nix` defines a Landlock-based
confined dev shell, so `nix develop` lands in an environment with the
project's tools that cannot harm the real system. (1) What interface covers
projects with different needs (occasional sudo, GPU, Wayland, GUI apps)?
(2) How is it reused across many projects?

## Summary

Landlock on cedrus (kernel 6.18, ABI 7, measured) cannot be the boundary: it
does not restrict pathname Unix sockets (session bus → `systemd-run --user`
escape, system bus → run0/polkit, ssh-agent, Docker) or UDP, and filters TCP
by port only. Use bubblewrap (user, mount, pid and net namespaces) plus
seccomp as the boundary with Landlock as an inner allowlist; the boundary
must be started by a launcher in the owner's config that runs `nix develop`
*inside* it, because anything a project flake starts is already running
unconfined.

## 1. What Landlock can do here

Measured on cedrus: `/sys/kernel/security/lsm` =
`lockdown,capability,landlock,yama,bpf,ima`; `landlock_create_ruleset(NULL,
0, LANDLOCK_CREATE_RULESET_VERSION)` returns **7**.

| ABI | Kernel | Adds |
|---|---|---|
| 1 | 5.13 | Filesystem access rights |
| 2 | 5.19 | `FS_REFER` (rename/link across dirs) |
| 3 | 6.2 | `FS_TRUNCATE` |
| 4 | 6.7 | TCP bind/connect, **by port only** |
| 5 | 6.10 | `FS_IOCTL_DEV` (ioctl on device files) |
| 6 | 6.12 | Scoping of abstract Unix sockets and signals |
| 7 | 6.15 | Audit log flags |
| 8 | 7.0 | `RESTRICT_SELF_TSYNC` |
| 9 | 7.1 | `FS_RESOLVE_UNIX`: pathname Unix sockets |
| 10 | 7.2 | UDP bind/connect/send |
| 11 | 7.3 | `RESTRICT_SELF_NO_NEW_PRIVS` flag |
| 12 | 7.4-rc | Capability and namespace use |

Sources: [landlock(7)](https://man.archlinux.org/man/landlock.7.en), kernel
`Documentation/userspace-api/landlock.rst` at v7.2, v7.3 and
[master](https://raw.githubusercontent.com/torvalds/linux/master/Documentation/userspace-api/landlock.rst).
ABI 11 = 7.3 and ABI 12 = 7.4-rc come from the doc text at those tags.

Still impossible even at ABI 12: per-method D-Bus filtering, filtering by
address or hostname, ioctl rules on descriptors already open (the inherited
tty: `TIOCSTI`), hiding paths (a denied path still answers `stat`), more than
16 stacked layers.

Properties that shape the design:

- **Inheritance only narrows.** A child domain is the intersection of its
  parent's rules, so a shell cannot be widened after it starts. More access
  means leaving and relaunching. Nested *narrower* sandboxes (tests without
  network, repo read-only) work and cost one of the 16 layers.
- **`no_new_privs` is required** for unprivileged use ("For unprivileged
  processes, setting the no_new_privs attribute is required", kernel docs). With
  it, execve ignores setuid bits, so `sudo` cannot gain root inside.
- These findings match the owner's earlier landrun test (DECISIONS 2026-12-05
  "App confinement reverted…"), which noted the same gaps. That entry says
  Landlock fits "wrapping one untrusted command (an agent, a build)",
  which a project shell is.

**Recommended layering** (the design the Codex CLI and Anthropic
sandbox-runtime have both moved to: both now enforce with bubblewrap +
seccomp on Linux, Codex keeps Landlock as a "legacy" path):

| Layer | Covers |
|---|---|
| bwrap mount namespace | Hides instead of denying: empty `$XDG_RUNTIME_DIR` (no buses, agents), only the project dir and `/nix/store` read-only, fresh `/proc` with its own pid namespace. The only way to close the socket gap on 6.18. |
| Network namespace (pasta, or none) | UDP, loopback, LAN and tailnet, address rules. Reuse `packages/sandbox-network/` from the reverted confinement work. |
| seccomp | `TIOCSTI`/`TIOCLINUX` on the tty, keyctl, bpf, perf, nested user namespaces where not wanted. |
| Landlock (inner) | Kernel-native filesystem allowlist that still holds if a bind is wrong, abstract-socket and signal scoping, device ioctl. Becomes able to replace bwrap's socket hiding at ABI 9 (kernel 7.1) and the network namespace for UDP at ABI 10 [nixpkgs availability of 7.1+ not checked]. |

## 2. Where the boundary must start

How `nix develop` runs ([src/nix/develop.cc](https://github.com/NixOS/nix/blob/master/src/nix/develop.cc)):
it evaluates the flake on the host, builds `<drv>-env` with `get-env.sh` to
capture the environment, writes an rcfile that sources `~/.bashrc`, the
variables and functions, then `eval "${shellHook:-}"`, and execs the
project's own `bashInteractive` with it.

Consequences:

- **A shellHook that execs a sandbox** (as
  [nix-cage](https://github.com/corpix/nix-cage) does) only protects an honest
  project from its later commands. Evaluation, import-from-derivation, the
  rcfile and the hook all run first, unconfined, and a hostile flake simply
  leaves out the exec.
- **direnv's `use flake` has no process boundary.** Checked here: `nix
  print-dev-env` for a flake whose shellHook is `echo HOOK_RAN_MARKER` emits
  `shellHook='echo HOOK_RAN_MARKER'` and `eval "${shellHook:-}"`, and
  nix-direnv evals that output, so the project's hook runs in the host shell
  on every `cd`. devenv's maintainers say the same of their design:
  "Nix evaluation/builds and the existing shell receiving direnv exports stay
  outside the runtime sandbox" ([devenv#3245](https://github.com/cachix/devenv/pull/3245)).
- **Sound order: a trusted launcher starts the sandbox, then runs `nix
  develop` inside it** (like `guix shell -C`). Run direnv inside too, never
  on the host.

What a hostile flake can still do through that order:

- With the nix-daemon socket inside the sandbox, it can build any derivation.
  Builds run as `nixbld` users in the Nix build sandbox, not as you, but
  fixed-output derivations "do not run in private network namespace"
  ([nix.conf](https://nix.dev/manual/nix/latest/command-ref/conf-file.html)),
  so the daemon reaches the network even when the shell has none. This only
  matters for a no-network shell.
- Store paths are world-readable, and it can fill the disk.
- Keep `accept-flake-config` off. Without it a flake's `nixConfig` can set
  only `bash-prompt*`, `flake-registry` and `commit-lock-file-summary`
  ([nix3-flake](https://nix.dev/manual/nix/latest/command-ref/new-cli/nix3-flake.html)).
- Pure evaluation cannot read host files outside its inputs.
- Not checked: whether Nix itself runs under Landlock without patches. A
  prior note says one project needed a patched Nix because Nix opens `/`
  ([2026-11-27](2026-11-27-app-compartmentalization-in-nix-configs.md)).
  Prototype this first.

## 3. Interface for varying access

What carries over from prior art:

- **Named capabilities with typed scopes, presets as bundles of them.**
  Flatpak (`--socket=wayland`, `--device=dri`), Codex (`read-only` /
  `workspace-write` / `danger-full-access` plus additive `writable_roots`).
- **The project requests, the user caps.** Claude Code: "A `false` in your
  user settings … holds even when a project's settings set `true`" ([docs](https://code.claude.com/docs/en/sandboxing)).
- **Deny wins over allow.** Deno: `--deny-*` beats `--allow-*`.
- **Grants that are really escapes are labelled as escapes.** Deno: "Treat
  `--allow-run` and `--allow-ffi` as equivalent to `--allow-all`."
- **The sandbox cannot edit its own policy.** nono keeps the profile
  directory read-only inside.
- Avoid rules whose meaning depends on order (Firejail's `noblacklist`).

This is the shape of the owner's earlier per-app intent design
(`docs/confinement-plan.md`, "Design: intent declared per app"): capabilities
rather than bwrap flags, one variant per value so an entry is never half set,
escape variants carry a reason. Sketch:

```nix
{
  preset = "gui";                    # cli | gui | gpu-compute: mkDefault bundles
  project.rw = [ "." ];
  network.internet = { };            # | none | localhost.ports = [ 5432 ]
  display.restricted = { };          # way-secure security context | none | trusted.reason
  gpu.render = { };                  # /dev/dri/renderD* | none | nvidia
  audio = { playback = true; capture = false; };
  dbus.talk = [ "org.freedesktop.Notifications" ];   # through xdg-dbus-proxy
  ssh.agent.keys = [ "deploy-myproj" ];              # dedicated agent, not the main one
  containers.podmanRootless = { };   # | hostDocker.reason (escape: root-equivalent)
  devices = [ { serial = "/dev/serial/by-id/usb-FTDI_X"; } ];
  kvm = true;
  host.actions.restart-db = [ "systemctl" "restart" "postgresql" ];  # see sudo
}
```

Risk of each grant, briefly:

| Grant | Risk |
|---|---|
| Wayland, raw socket | Clipboard, screencopy, input injection. Prefer the security-context socket. |
| X11 | Escapes the Wayland boundary. Leave it out. |
| GPU | Kernel driver attack surface. Render nodes only, never `card*`. |
| Audio | `pipewire-0` only, never `pipewire-0-manager`. Capture is a separate grant. |
| Raw session bus | `systemd-run --user` escape. Use the proxy only. |
| SSH agent | Signs with every loaded key. Use a dedicated agent. |
| Docker socket | Root on the host. Use rootless podman inside instead (needs nested user namespaces). |
| `/dev/kvm`, one serial device | That device's attack surface. |

**sudo.** It cannot work inside (`no_new_privs`).

- run0 and pkexec reach polkit over the system bus, which on ABI 7 only a
  mount namespace can hide. Code inside could also wait for the moment you
  type the password.
- A broker that accepts free-form commands is an escape. The sandbox can
  write `./build.sh` and ask to run `bash build.sh`, so the prompt does not
  show what runs.
- Recommendation:
  - Default: use a separate host terminal (a niri keybind).
  - Optional: a host broker limited to **named actions declared in the
    owner's config**, approved on the host and never through the sandbox's
    display, with no arguments taken from paths the sandbox can write.

## 4. Reuse across projects

| Model | Update across projects | Contains the project's own hook/eval |
|---|---|---|
| Flake template (`nix flake init -t`) | Copies drift | No |
| Library or flake-parts module as a flake input ([nix-cage](https://github.com/corpix/nix-cage), [sandnix](https://github.com/srid/sandnix)) | One lock bump per project, and the project controls its lock | No |
| devenv built-in ([#3245](https://github.com/cachix/devenv/pull/3245), nono-based, open, milestone 2.5) | Upstream | No (stated in the PR) |
| **Launcher in the owner's config** | One place | **Yes** |

Recommended: a launcher (say `devsh`) in this repo's Home Manager config owns
the enforcement code, the presets and the per-user ceiling. A project only
ships a **request as plain data** (e.g. `.devsandbox.toml`), which the
launcher parses itself instead of evaluating the project's Nix on the host.
The effective policy is the request intersected with the owner's ceiling,
plus the owner's own grants for that project. A request above the ceiling is
an error naming the capability, not a silent drop. The first run and any
change to the request need approval keyed by the file's hash (like `direnv
allow`); no prior art found does this. Projects stay usable without the
framework: their `devShells` are plain.

[island](https://github.com/landlock-lsm/island), by the Landlock
maintainers, is the nearest existing tool: TOML profiles chosen by working
directory, a shell hook, isolated XDG and TMPDIR directories. It is WIP
(last push 2026-05) and Landlock-only, so it has the ABI 7 gaps.

## Unresolved

- Whether a Linux 7.1+ kernel (ABI 9, sockets) is available in nixpkgs for
  cedrus. If so, it would let Landlock replace part of bwrap's job.
- Whether `nix develop` works under Landlock without patches (prototype).
- GUI apps inside the shell need the way-secure security-context work from
  the reverted confinement (DECISIONS 2026-12-05). Reusing it means reviving
  part of that patch.
- Not checked: flox, devbox, Snap interfaces, devcontainer features,
  jail.nix's current status (sourcehut 502).

## Follow-up: the owner writes the flake (2026-12-05)

Owner direction: sudo only from a host terminal. The flake is written by the
owner and trusted; only third-party dependencies (npm/pip/cargo packages, the
tools they run) are not. Under that threat model:

- **The project flake may own the policy.** Its evaluation and shellHook are
  trusted, so a shellHook that execs into the sandbox (the nix-cage pattern)
  is enough. `nix develop` resolves the environment on the host and the
  sandbox inherits it, so Nix itself need not run inside. That avoids the
  daemon socket (an optional grant for `nix build` inside) and the open
  question of Nix under Landlock.
- **Reuse:** a library or flake-parts module in a small flake the owner
  publishes, taken as an input by each project. A policy fix is a
  `nix flake update <input>` per project. No ceiling or approval step,
  because nothing untrusted writes the request.
- **Access levels are separate devShells** (`.#default` CLI-only, `.#gui`,
  `.#gpu`). Landlock and namespaces cannot widen a running shell, so changing
  level means leaving and entering another shell.
- **New hole: the sandbox can write the trusted files.** The project dir is
  writable, so a dependency's install script could edit `flake.nix`,
  `flake.lock` or `.envrc` (run unconfined at the next `nix develop`), or
  `.git/config` (`core.fsmonitor`, `core.hooksPath`) and `.git/hooks`, which a
  host `git` runs. Bind those read-only over the writable project dir; with
  `.git/config` and `.git/hooks` read-only, git inside still commits.
- **Everything that runs dependency code must run inside**, not only the
  shell: editors and language servers too (rust-analyzer runs build scripts
  and proc macros by default; tsserver loads plugins from `node_modules`). So
  terminal nvim runs from the confined shell, and direnv's `use flake` does
  not fit: it exports the environment into the host shell, and the
  dependency tools then run unconfined.
- **Landlock still cannot be the boundary at ABI 7.** A malicious install
  script reaches the session bus and gains persistence through
  `systemd-run --user`; only a mount namespace hides the socket today.
