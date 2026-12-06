### Nix Workflow

This repo's root is the flake root. Always work from here.

Available hosts (under `profiles/hosts/`):
```
ls profiles/hosts/
```
If the user does not specify a host, ask which one they want to change.

**Build check** (fast, no side effects):

Hosts are declared under `configurations.nixos` in `profiles/hosts/<host>/default.nix`:

```
nix build .#nixosConfigurations.<host>.config.system.build.toplevel --no-link --print-out-paths 2>/dev/null
```

Build-check only hosts whose architecture matches this machine (`nix eval --raw .#nixosConfigurations.<host>.pkgs.stdenv.hostPlatform.system` vs `nix eval --raw --impure --expr builtins.currentSystem`). A host of another architecture builds under emulation: slow, and it leaves gigabytes of unrooted paths in the store. Check such a host only when the change can't be verified otherwise (e.g. it touches only that host or an architecture-specific package), and ask the user first. When skipping it, say so and build just the changed package for its system if needed (`nix build .#packages.<system>.<name>`). After a cross-architecture check, delete what it left: unrooted outputs in its closure (`nix-store -qR --include-outputs <toplevel drvPath>` intersected with `nix-store --gc --print-dead`, then `nix store delete --skip-live`).

**Key conventions**:
- Module files go under `modules/` and are auto-discovered by `import-tree`.
- `globals/` holds flake-wide facts (`identity`, `tailnet`): each file declares a top-level option on `generic.base` and sets it, so every config reads `config.identity` / `config.tailnet` without importing anything. Keep it to facts about the owner and the machines.
- Each file declares `flake.modules.homeManager.<name>` (or `systemManager`, `generic`).
- Host config at `profiles/hosts/<host>/default.nix` lists which modules to include; the other files in that directory add to `flake.modules.nixos.<host>` / `flake.modules.homeManager.<host>`, one file per module or service they configure (e.g. `backup.nix`, `xremap.nix`).
- A module's kept state (`persistence.directories` / `persistence.files`) comes first in its config, right after `imports`, so what survives a reboot is visible at a glance. Exception: a host's `persistence.nix` sets up the storage itself (its mount, `persistence.storage`, the key path) and lists host-only kept paths after that.
- Including a module turns it on: modules have no `enable` switch (exception: a module replacing an upstream one keeps its option shape, e.g. `services.tailscale.serve`).
- Host-specific values live in the host directory, set through options the module exposes (e.g. `profiles/hosts/cedrus/latex.nix` sets `dev.latex.engine`). An option the host must set has no default, so forgetting it fails at evaluation.
- Options for a tool Home Manager doesn't cover yet go under `programs.<tool>`, so a future upstream module with the same option fails evaluation and gets noticed.
- A user profile (`profiles/users/`) defines the account and grants only `wheel`. Other groups are granted per host in their own file, with a comment on the risk accepted (e.g. `profiles/hosts/cedrus/usbguard.nix`).
- `packages/<name>.nix` (`callPackage` style) holds software with an upstream source (a program or library fetched from a release or tracked branch, so `nix-update-git` can update it) and anything used by more than one module, host, test or dev shell. Everything else stays in the module that uses it: scripts and wrappers written for that module, and fetched data it reads as config (resolver lists, `user.js`, CSS themes, doc pages, skill files). `flake/packages.nix` builds each package once as flake package `<name>`, in one scope so a package can take another as an argument; modules use `inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.<name>`.
- Something placed somewhere shared (a `lib.*` value, a shared file or directory, a base module) must make sense for everything at that level. If only one consumer uses it, it lives with that consumer.
- Per-language and per-feature config stays in its own file even when several files repeat the same small block. Don't merge it into a shared file: the behaviour should come and go with its module.
- `modules/dev/languages/<lang>.nix` declares the language (`dev.languages.<lang>.packages`) and any options only that language has (e.g. `dev.latex.engine`). Editor files (`editors/<editor>/lang/<lang>.nix`) react to `config.dev.languages ? <lang>` and read those options; they don't declare options.
- Remove settings that only restate an upstream default, except privacy- or security-relevant ones (closed firewall ports, agent forwarding off, telemetry or location services off). Keep those written out with a comment, so they stay visible and survive a default change. Use a plain value, so a module that sets the opposite fails evaluation; use `lib.mkForce` only when an upstream module sets the opposite at normal priority, and cite it (e.g. `hardware.steam-hardware.enable` in `modules/gaming/steam.nix`). A module may exist only for such pins (e.g. `modules/networking/firewall.nix`, `modules/services/geoclue.nix`).
- `pkgs` is available inside the inner `flake.modules.*` function, not the outer one — the outer function receives `{ inputs, ... }`.
- Prefer `fetchFromGitHub` over flake inputs for non-Nix repos (no `flake.nix`). Prefer stable release tags when available, using the package's `version` in the fetch (e.g. `rev = "v${version}";` inside `mkDerivation rec { ... }`, as in `packages/codeburn.nix`) so `nix-update-git` updates the version and source hash together. Check new fetches with `nix-update-git --check <file>`.
- Use branch tracking only when stable releases are unavailable or explicitly requested. In that case, use a standalone `let` fetch with a pinned `rev`, `hash`, and `# follow:branch <branch>`, then `inherit src;` in the derivation (e.g. `packages/unicode-highlight-nvim.nix`). The current updater's derivation rule ignores branch-follow directives on inline `src` fetches.
- After editing nix files, if there are newly added files, `git add` them before building — the flake evaluates the git-tracked tree.
- Guard every temporary change with an eval-time `warnings` entry that fires once the reason for it goes away. This covers version pins (a package taken from an older nixpkgs through the `mv` module argument, `mv.versions.<pkg>`), workarounds and vendored copies to revert (e.g. the desktop-entry check in `modules/desktop/wayscriber.nix`), and features held back until upstream supports them. Prefix the message with the file name and say what to change or remove, including the warning itself.
- Do NOT apply changes (no `home-manager switch`, no `hm`). Build-check only; the user will apply themselves.
- When modifying configs that have runtime behavior (e.g. nvim, neovim, shell configs, services), try your best to test different workflows after building to ensure the modification is correct — not just that it builds.
