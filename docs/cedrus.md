# cedrus

| | |
| --- | --- |
| Role | Desktop |
| Stack | NixOS, [niri](https://github.com/YaLTeR/niri), [dux-shell](https://github.com/duxlabs-dev/dux-shell) |
| Account | `yuxqiu` |
| Host files | `profiles/hosts/cedrus/` |

## Ephemeral root

`/` is a tmpfs. [docs/ephemeral-root.md](ephemeral-root.md) explains how it
works and how to keep new paths; the README's
[*Setting up a machine*](../README.md#setting-up-a-machine) covers setting up
another one.

Host-only kept paths are in `profiles/hosts/cedrus/persistence.nix`. They
include documents, the dotfiles checkout, and the Gurobi license in
`/opt/gurobi`.

### Disk layout

The recommended layout from
[docs/ephemeral-root.md](ephemeral-root.md#recommended-disk-layout), set up in
`profiles/hosts/cedrus/disks.nix`:

- One LUKS2 partition (`nvme0n1p5`, named by its PARTUUID) holds btrfs. Its
  passphrase is asked at boot.
- The `@nix` subvolume is mounted at `/nix` and `@persist` at `/persist`,
  the persistent filesystem.
- TRIM does not pass through the encryption (`allowDiscards = false`), so
  NixOS's weekly `fstrim` timer (on by default) trims nothing.

The ESP (`/boot`) is shared with Windows and is not encrypted.

## Device quirks

These links cover hardware and OS fixes that do not belong in the Nix config.

**Keyboard**

- [Connecting a Sofle over Bluetooth (BT_CLR)](https://www.reddit.com/r/ErgoMechKeyboards/comments/1j4k8gy/my_nicenano_sofle_wont_connect_via_bluetooth/)
- [Pairing a Logitech K380 via `bluetoothctl`](https://unix.stackexchange.com/questions/590221/pairing-logitech-k380-in-ubuntu-20-04)
