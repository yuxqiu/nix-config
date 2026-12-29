# Integrity of kept state under impermanence

Research date: 2026-11-26. The question: kept paths are writable by every process running as the user, and many of them hold config that later runs code or redirects traffic. Does protecting them reduce to sandboxing, or are there other options? Setup: cedrus, impermanence `fa627f4`, Home Manager `6a13737`, persistent filesystem ext4 (no snapshots). This builds on `2026-11-25-default-app-sandboxing.md` (sandboxing) and `2026-11-25-same-user-network-redirection.md` (Firefox policy, root-run checks).

**Bottom line: only partly. Stopping a same-uid writer *during* a session needs a second boundary (a sandbox or another uid). Stopping that write from *surviving a reboot* does not, for any file whose whole content Nix can declare: re-create it every boot, or bind it read-only from the store. Root-owned policy files (Claude Code, Codex, Firefox) cover config that apps store in their own data files. What is left after that is state that is both written by the app and run as code: plugin caches, installed Flatpaks, Steam games. Only isolation helps there.**

Order of work:

1. **The dotfiles checkout is kept, writable, and applied as root.** It is the largest item. Before `nh os switch`, refuse a dirty tree and a HEAD without a valid signature. Commits here are SSH-signed, but `git log --format=%G?` prints `N` because `gpg.ssh.allowedSignersFile` is not set. This check only holds if the signing key needs a confirmation that same-uid code cannot give (approach A in the sandboxing note).
2. **Re-create declared config at boot.** Set `force = true` on Home Manager files inside kept directories. Stop keeping `~/.ssh` as a whole. Switch Codex to immutable settings, with project trust declared in Nix.
3. **Add root-owned policy for config inside data files.** Claude Code `/etc/claude-code/managed-settings.json`, Codex `/etc/codex/requirements.toml`, and NixOS-level Firefox policies.
4. **Run a root boot-time check** on the mutable files that remain, and alert to the system journal.
5. **Later:** run coding agents as their own uid, and sandbox untrusted code (earlier note).

| Direction | Protects | Cost | NixOS maturity | Applies to |
|---|---|---|---|---|
| 1 Split config from data | Survival across reboot | Low–medium per app; some apps mix both in one file | Native (HM `home.file`, `force`) | `.claude/settings.json`, `.ssh/config`, `.codex/config.toml`, Firefox `user.js` |
| 2a Read-only bind from store | In-session and reboot, per file | Medium; app cannot save that file | No impermanence option; plain mount units | Same files as 1, where the app must not write |
| 2b Root-owned policy | In-session and reboot, for the keys it covers | Low | NixOS Firefox module; Claude and Codex files via `environment.etc` | `.claude.json` MCP list, `.claude/plugins`, hooks, `.codex/hooks.json`, Firefox profile |
| 2c `chattr +i` | One file | High; breaks HM activation | Manual | Not recommended |
| 3 Integrity check | Detection only | One root unit and a baseline | osquery module; AIDE has no module | Whatever 1–2 leave mutable |
| 4 Separate uid | Cross-app writes, fully | High (repo access, credentials, GUI) | DIY; hakurei for GUI | `.claude`, `.codex`, opencode dirs |
| 5 Landlock / AppArmor | Writes by confined processes only | High: every other writer must be confined | Landlock via wrappers; AppArmor module, few profiles | Same as 6 |
| 6 Sandboxing | Untrusted code never reaches `$HOME` | See earlier note | See earlier note | All of `$HOME`, if the sandbox hides it |

## 1. Config re-created every boot

Impermanence keeps paths as plain read-write binds: directories are `bind` mounts (`nixos.nix`), and files are `mount -o bind` or a symlink (`mount-file.bash`; `fileOpts.method` is `auto|symlink` only, `submodule-options.nix`). The upstream intent is that persistence is for runtime state and that config comes from `home.file`/`environment.etc` ([NixOS Discourse](https://discourse.nixos.org/t/what-does-impermanence-add-over-built-in-functionality/27939)). I found no published config that keeps single files *for integrity reasons* [not surveyed widely].

A Home Manager link inside a kept directory is stored on the persistent filesystem, so a process can replace it. At the next boot the HM service sees a collision. With `backupFileExtension = "hm-bak"` (set in `modules/base/nixos/base.nix`) the foreign file is moved aside. If `<file>.hm-bak` already exists, activation fails ("would be clobbered", [check-link-targets.sh @6a13737](https://github.com/nix-community/home-manager/blob/6a13737c0ed27c7c285f59e3be423ed972aa605f/modules/files/check-link-targets.sh)). An attacker can plant that backup file to break re-linking, which leaves the forged file in place and makes the failure loud. `home.file.<n>.force = true` skips the check and runs `ln -Tsf` (`modules/files.nix#L376`), so the declared file always wins.

Per app:

- **Claude Code.** `~/.claude/settings.json` is an HM link (checked), so `force` fixes it. `~/.claude.json` is kept and holds MCP servers and trust decisions ([settings docs](https://code.claude.com/docs/en/settings)). That is config in a data file, which needs 2b. `~/.claude/hooks/`, `skills/` and `plugins/cache` hold code inside the kept directory.
- **Codex.** `mutableSettings = true` merges the declared keys into a writable `config.toml` and keeps any foreign keys ("preserving settings added by Codex or the user", HM `programs/codex/options.nix`). Codex writes `trust_level` there, and trusted projects load their `.codex/` layers ([config reference](https://learn.chatgpt.com/docs/config-file/config-reference)). So declaring the projects in Nix and going immutable closes both doors. The cost: trusting a new directory needs a rebuild. `~/.codex/hooks.json` is a regular kept file.
- **ssh.** The user file wins over `/etc/ssh/ssh_config` (first value obtained is used, user before system: [ssh_config(5)](https://man.openbsd.org/ssh_config)), so a system file cannot override it. Instead, point `UserKnownHostsFile` into a kept state directory and stop keeping `~/.ssh`. On cedrus it holds only `config` (HM link), `known_hosts` and `sockets` (checked).
- **Firefox.** HM `user.js` is re-read at every start and overrides `prefs.js`, but only for the keys it lists. Extensions and proxy keys need the policy in 2b.

## 2. Immutable layers that same-uid code cannot override

**Read-only bind over a file.** Tested in a user namespace, a read-only bind over `kept/settings.json` gave `EROFS` on write, and `EBUSY` on renaming over it or away from it. A nested user namespace could not unmount it ("not mounted": mounts inherited from a more privileged namespace are locked, [mount_namespaces(7)](https://man7.org/linux/man-pages/man7/mount_namespaces.7.html)). Two conditions:

- The source must be a store path, not the copy on `/disk`, which the user can write.
- The parent must itself be a mount point (kept directories are). A plain parent directory can be renamed away and recreated.

This needs systemd mount units outside impermanence. The app then cannot save to that file. The docs say such changes "apply to the current session and [are] gone in the next one" ([settings docs](https://code.claude.com/docs/en/settings)).

**Root-owned policy that takes precedence:**

- **Claude Code** reads `/etc/claude-code/managed-settings.json`, `managed-settings.d/` and `managed-mcp.json`. "No user, project, local, or `--settings` value overrides them" ([managed settings](https://code.claude.com/docs/en/managed-settings)). The relevant keys ([settings reference](https://code.claude.com/docs/en/settings-reference)):
  - `allowManagedHooksOnly`: runs only managed hooks and hooks from plugins that managed settings force-enable. It also restricts `statusLine` to managed settings, so the current statusline must move there.
  - `allowManagedMcpServersOnly`.
  - `strictKnownMarketplaces`.
  - `strictPluginOnlyCustomization`: blocks skills, agents, hooks and MCP servers from user and project sources.

  Project `.claude/settings.local.json` in any kept repository is another door, and these keys close it too. Not covered: the `env` block (for example `NODE_OPTIONS`) and helper commands such as `apiKeyHelper` [unverified whether a managed key restricts them].
- **Codex** reads `/etc/codex/requirements.toml`: "admin-enforced constraints that users can't override". Its `mcp_servers` allowlist enables a server only when name and identity match ([managed configuration](https://learn.chatgpt.com/docs/enterprise/managed-configuration)). `allow_managed_hooks_only` [unverified in primary docs; described in secondary guides citing the config reference].
- **Firefox** `/etc/firefox/policies`, as in the redirection note.

**`chattr +i`** stops rename and deletion, but HM activation then fails on those paths (redirection note). Use the measures above instead.

## 3. Integrity checking

The checker must run outside the user's domain: a root system unit at boot, before the HM service, writing to the system journal (redirection note §3). "Erase your darlings" diffs the root against a blank snapshot to find stray state ([grahamc](https://grahamc.com/blog/erase-your-darlings/)). Here the tmpfs already does that for `/`, so the question shrinks to the kept paths. Check, against a root-owned allowlist and baseline:

- every HM-managed path is a link into `*-home-manager-files`;
- no stray `*.hm-bak` files;
- the key sets of `~/.claude.json`, `config.toml`, `hooks.json` and Firefox `extensions.json`;
- `.git/hooks` and `.claude/settings.local.json` in kept repositories.

fs-verity locks a file's content but not its name, so a rename replaces it. IMA appraisal rules select by owner, filesystem or LSM label, not by path ([ima_policy ABI](https://www.kernel.org/doc/Documentation/ABI/testing/ima_policy)), so on its own it cannot target `~/.codex/config.toml`. cedrus is on ext4, so it has no btrfs snapshot history. That arrives with the recommended layout in `docs/impermanence.md`.

## 4. Per-app identity

Android gives each app its own uid and a private data directory. An app's config is writable only by that app ([Android sandbox](https://source.android.com/docs/security/app-sandbox)). The desktop analogue is coding agents under an `agent` user with its own kept home. Then `.claude` and `.codex` are out of reach of the session's other apps, and the reverse holds too. systemd `DynamicUser=` applies to system services only. The user manager cannot switch uid, so this means `run0 --user=agent` or a system service with a socket. The costs: repository access through group or ACL, the GitHub broker (`2026-11-03-agent-github-credentials.md`), and terminal UX. This is the only option that stops cross-app writes without a sandbox.

## 5. Kernel access control

Landlock is opt-in per process, so a rule "only `claude` writes `~/.claude`" means confining every *other* process. That is default sandboxing again. AppArmor confines only processes that have a profile. Unconfined ones write anywhere, so it has the same shape. The NixOS state is in the sandboxing note. `noexec` on kept mounts (a ChromeOS-style idea) does not stop config that calls `bash` [ChromeOS mount flags unverified].

## 6. Sandboxing, and how other systems treat state

A sandbox solves cross-app writes only if it hides or read-only-binds the kept paths of *other* apps. A Flatpak with `--filesystem=home` does not. Qubes keeps only `/home`, `/rw` and `/usr/local` in an AppVM; the root is reset from the template ([templates](https://doc.qubes-os.org/en/latest/user/templates/templates.html)). Kept state there is trusted as far as the qube is, and disposables are the answer to state you do not trust. Android and iOS tie state to the app that owns it. Silverblue protects only the OS image. All of these put the boundary around *who may write*, not around the files.

**Conclusion:** sandboxing (or another uid) is needed for in-session protection and for app-written code. Survival across reboot of declared config can be cut with boot-time re-creation, read-only binds and root policy, at low cost.
