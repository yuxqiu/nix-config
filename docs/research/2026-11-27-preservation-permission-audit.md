# Preservation permission audit (2026-11-27)

Question: if nix-community/preservation replaced impermanence, which kept
paths would change owner or mode on the first boot?

## Why it matters

- impermanence copies each kept directory's owner and mode from the storage to
  the live path; the declared `mode`/`user`/`group` apply only when it creates
  a directory.
- preservation (rev `00be7f7`, `lib.nix:156-189`) writes a systemd-tmpfiles
  `d` rule with the declared owner and mode for both the storage and the live
  path. tmpfiles.d(5) for `d`: "The mode and ownership will be adjusted if
  specified." Undeclared means `root:root 0755` (system) or `<user>:<primary
  group> 0755` (per-user), applied at every boot.
- Missing parents of per-user paths are created `<user> 0755`, also by `d`
  rules (`mkIntermediateUserDirectories`, migration guide "Intermediate path
  components"). The home directory takes `users.users.<name>.homeMode`.

## Method

Declared entries from `nix eval` of `environment.persistence` and each Home
Manager user's `home.persistence` (69 paths on cedrus, 14 on dracaena).
`stat` on each live path (a bind mount, so it shows the storage directory) and
on every parent. Read-only.

## cedrus

21 of 65 kept directories differ; every one would be loosened or re-owned:

| Path | Would become | Actual |
| --- | --- | --- |
| `/var/cache/restic-backups-home` | root:root 0755 | root:root 700 |
| `/var/cache/restic-backups-ios` | root:root 0755 | root:root 700 |
| `/var/lib/fprint` | root:root 0755 | root:root 700 |
| `/var/lib/lockdown` | root:root 0755 | usbmux:usbmux 2775 |
| `/var/lib/AccountsService` | root:root 0755 | root:root 775 |
| `/var/lib/tailscale` | root:root 0755 | root:root 700 |
| `/var/lib/bluetooth` | root:root 0755 | root:root 700 |
| `~/.local/share/docker` | 0755 | 710 |
| `~/.local/state/nvim/undo` | 0755 | 700 |
| `~/.local/state/nvim/shada` | 0755 | 700 |
| `~/.config/Paseo` | 0755 | 700 |
| `~/.local/share/opencode-goal-plugin` | 0755 | 700 |
| `~/.opencode-goal-plugin` | 0755 | 700 |
| `~/.zoom` | 0755 | 700 |
| `~/.config/Slack` | 0755 | 700 |
| `~/.local/state/hister` | 0755 | 750 |
| `~/.local/share/flatpak` | 0755 | 700 |
| `~/.local/share/dankcal` | 0755 | 700 |
| `~/.local/state/zsh` | 0755 | 700 |
| `~/.local/share/Steam` | 0755 | 700 |
| `~/.local/state/wireplumber` | 0755 | 700 |

Not kept but affected: `~/.local/state/nvim` (parent of the two nvim kept
directories) is 700 and would become 0755. `~` is 700 and stays so
(`homeMode`).

Kept files: `~/.config/zoom.conf` is 600; `~/.claude.json`,
`~/.config/zoomus.conf` 644; `/etc/machine-id` 444. A bind-mounted file that
already exists is mounted as is; the declared mode matters only if
preservation creates it.

`/var/lib/lockdown` (usbmuxd pairing records, setgid group-writable) is the
one where a wrong owner breaks something: iOS pairing and the `ios` restic
backup.

## dracaena

1 of 9 kept directories differs: `/var/lib/tailscale` would become
root:root 0755 (actual 700). `/var/lib/acme` (acme:acme 755) and
`/home/snowflake/.paseo` (snowflake:users 700) match their declarations.

Kept files, all bind mounts of existing files (mounted as is): SSH host keys
`ssh_host_rsa_key` and `ssh_host_ed25519_key` root 400,
`ssh_host_mldsa44_ed25519_key` root 600, `~snowflake/.claude.json` 600,
`/etc/machine-id` 444. If they were switched to `how = "symlink"` as
preservation's migration guide suggests for host keys, the targets keep their
modes (preservation does not touch a link target without
`createLinkTarget`).

## Follow-up

All 21 entries now declare the mode found here (DECISIONS 2026-11-27 "Kept
directories declare their real mode"); a re-run shows no differences on either
host.
