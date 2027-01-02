# dracaena

| | |
| --- | --- |
| Role | Headless cloud server that runs coding agents |
| Architecture | aarch64 |
| Provisioning | Declarative, with [disko](https://github.com/nix-community/disko) and [nixos-anywhere](https://github.com/nix-community/nixos-anywhere): `os-install dracaena root@<ip>` |
| Host files | `profiles/hosts/dracaena/` |

## Accounts

- **`bot`** runs the coding agents. It has key-only SSH and no sudo. Its only
  stored Git hosting credential is the bot account's own `gh` login
  (`homeManager.gh`). SSH keys are loaded into its ssh-agent by hand
  (RUNBOOK, "SSH keys from Proton Pass").
- **Root** logs in over SSH with the owner's key.

## Deploy

Run `os-switch dracaena root@<host>`. The system is built on the server.

The server can also build x86_64 packages under QEMU emulation
(`profiles/hosts/dracaena/binfmt.nix`), so agents there can check updates for
every host (RUNBOOK, "Check every host on a small machine").

## Storage

- Root is on tmpfs (`nixos.persistence`).
- The disk holds the btrfs subvolumes `@nix` and `@persist`, with no disk
  encryption: unlocking a cloud VM at boot would need SSH in the initrd or a
  virtual TPM.
- Kept state:
  - SSH host keys;
  - the age key;
  - the ACME account and certificate;
  - the Tailscale identity;
  - the WARP registration;
  - the agent account's repositories (`~/dev`; clone projects there), agent logins, the `gh` login, `~/.cache/nix`, Paseo data (`~/.paseo`) and Rex's saved sessions (`~/.local/state/rex`).

## Reinstall without losing state

Run this command with the server's public IP, not the `dracaena` alias:

```sh
os-install dracaena root@<public IP> --keep-state --build-on remote
```

The command does the following:

1. Copies the kept paths and the age key from the running server into memory.
2. Wipes the disk and installs.
3. Unpacks the kept paths and the age key into `/persist` before the first
   boot.

Nothing is regenerated, and `.sops.yaml` does not change. `--build-on remote`
builds on the server itself: cedrus would build aarch64 under emulation, which
is slow.
