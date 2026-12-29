# Per-VM Home Manager files in vm-run's shared agent storage

Question: in the `agent`/`forge` storage (kept directories such as `~/.claude`
bind-mounted from a host directory shared over virtiofs, several VMs at once),
how can the entries Home Manager (HM) creates exist only in each VM while
everything the tools write (logins saved by rename, history, skills an agent
installs into the same `skills/` directory) persists?

Summary: no mount-level design gives exactly these semantics; the closest
(mergerfs) leaks a tool's rewrite of an HM file into storage and hides it in
its own VM. The tools themselves offer system-level config and skill paths
for almost every HM file, so the HM files can leave the kept directories; the
two files that cannot move get a link with a fixed target, identical in every
VM and build.

## Mount-level designs

| Design | Verdict | Why |
| --- | --- | --- |
| Kernel overlayfs, upper = shared storage | No | virtiofs works as upper since Linux 5.7 (needs virtiofsd `--xattr` and `userxattr`, because an unprivileged virtiofsd cannot set `trusted.*`). But "If files are accessed from two overlayfs mounts which share or overlap the upper layer and/or workdir path, the behavior of the overlay is undefined" (Documentation/filesystems/overlayfs.rst), and guests cannot detect each other. Writes through the merged view, HM's symlinks included, always go to upper. A deleted or replaced HM path leaves a whiteout or file in the shared upper that hides it in every VM and later build (tested). |
| fuse-overlayfs, unionfs-fuse | No | Same whiteout/copy-up leak into the shared upper (tested: char-device whiteout; `.unionfs/…_HIDDEN~`). |
| mergerfs: RO branch = build-time link farm of HM entries, RW branch = storage | Closest | Tested in user namespaces with mergerfs 2.42.0: rename-saved credentials, history appends and new skill directories land in storage; HM links stay per-VM; removing or renaming an HM link fails with EROFS. Gaps: a tool that renames a new file over an HM path writes it to storage, and the HM link (searched first) hides it again in that VM; a file created in a directory only the RO branch has clones an empty directory into storage; one FUSE daemon per kept directory in the guest. HM activation should find its links already in place (`linkNewGen` skips links that already point at the new generation, `modules/files.nix`), not tested. |
| Bind mounts over single HM files | No | Needs a placeholder on storage; `ln -sf` and rename onto a mount point fail with EBUSY (tested), which breaks HM's linking. |
| tmpfs over an HM directory (`skills/`) | No | Works mechanically (tested), but skills an agent installs there are lost. |
| HM state (`~/.local/state/home-manager`) kept per VM, legacy or putter activator | Partial | Legacy cleanup runs only when `gcroots/current-home` exists (`cleanOldGen`, `modules/files.nix`), and it removes any link into any `*-home-manager-files` tree, including another VM's. Putter (experimental, `home.fileActivator`) deletes only exact-match links from its state, but its state is built from the new config when missing, so removed files are never cleaned. Neither makes links per-VM. |

Prior art: neither impermanence nor preservation can exclude entries from a
kept directory (preservation `options.nix`: `how = bindmount|symlink` only).
The community pattern is to keep narrower subpaths, or to move config out of
the state directory (Claude Code managed settings, real files written at
activation).

## Tool-level paths outside the kept directories

| HM file today (kept dir) | Can move to (per-VM, guest NixOS `environment.etc` or not kept) | Effect |
| --- | --- | --- |
| `~/.claude/settings.json` | `/etc/claude-code/managed-settings.d/*.json` | Managed tier: "Nothing in your own settings files or `--settings` overrides a managed key" (code.claude.com/docs/en/settings); lists such as `permissions.allow` still merge. Server-managed settings win first if an org sends them (none for this login: `remote-settings.json` is `{}`). A symlink leading outside `/etc/claude-code` gets a `/status` warning, so install as a copy (`mode`). |
| `~/.claude/CLAUDE.md` | `/etc/claude-code/CLAUDE.md` | Same effect; loads every session. |
| `~/.claude/skills/<name>` | `/etc/claude-code/.claude/skills/<name>` | Same effect (skills docs: "`/etc/claude-code/.claude/skills/<skill-name>/` on Linux"). On a name clash the managed skill wins over a personal one. Claude Code does not read `~/.agents/skills`. |
| `~/.codex/config.toml` | `/etc/codex/config.toml` | System layer, lowest precedence (codex-rs `config/src/loader/README.md`, rust-v0.173.0); tables merge recursively, so Codex's own writes to `~/.codex/config.toml` (trust levels) still win and the `mutableSettings` merge is not needed in the guest. |
| `~/.codex/skills/<name>` | drop; `~/.agents/skills` (already written, not kept) | Codex reads `$HOME/.agents/skills` as User scope; `$CODEX_HOME/skills` is "Deprecated … kept for backward compatibility" (`ext/skills/src/host_roots.rs`). Today every skill is listed twice. |
| `~/.gemini/skills/<name>` | drop; `~/.agents/skills` | agy 1.5.16 changelog (in the binary): "Added discovery of user-global skills in `~/.agents/skills`". |
| `~/.codex/AGENTS.md` | cannot move | Read only from `$CODEX_HOME` (`codex-home/src/instructions/mod.rs`), which also holds the state. |
| `~/.gemini/antigravity-cli/settings.json` | cannot move | No system path found; `ANTIGRAVITY_GEMINI_DIR` moves the state too. Its two HM keys may be Gemini-CLI keys agy ignores [unverified]. |
| opencode, devin | already outside | `~/.config/opencode`, `~/.config/devin` are not kept. |

For the two files that cannot move, a link with a fixed target works: the
guest's tmpfiles writes `~/.codex/AGENTS.md -> /etc/vm-run/codex/AGENTS.md`
(and the same for agy's settings), and the guest's `/etc` holds that build's
content. The link stored in the shared directory is the same in every VM and
build, so concurrent VMs from different builds each read their own content,
and the name never goes stale because it is always configured.

## Side findings

- Codex's `~/.codex/config.toml` on this host still has `[mcp_servers.lsp]`
  (agent-lsp, removed 2026-11-27): the `mutableSettings` merge never removes
  keys.
- `~/.devin/plans` (Devin CLI) is not in any `persistence` list.

## Unresolved

- Nothing here was run end to end in a vm-run guest; the tool-level paths are
  from docs and binaries (Claude Code 2.1.334, Codex 0.173.0, agy 1.5.21).
- Whether agy ignores the HM settings keys.
- Whether Codex's `developer_instructions` could replace the global AGENTS.md
  with equal effect.
