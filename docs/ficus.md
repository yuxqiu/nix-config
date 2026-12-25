# ficus

| | |
| --- | --- |
| Role | Raspberry Pi 4B at home: Tailscale exit node |
| Architecture | aarch64 |
| Provisioning | Declarative, with [disko](https://github.com/nix-community/disko): `os-flash ficus /dev/<card>` writes the microSD card on cedrus |
| Host files | `profiles/hosts/ficus/` |

## Accounts

- **Root** is the only account. SSH accepts the owner's key only. Root's
  password (`root-password` in the secrets file, a yescrypt hash) is for
  console logins: the USB console below, or a screen and keyboard on the Pi.

## Network

- NetworkManager (`nixos.nm`) runs Ethernet and Wi-Fi, both with DHCP.
  Ethernet is preferred: its default route metric is 100 and Wi-Fi's is 600,
  so Wi-Fi carries traffic only when no cable is connected. The Wi-Fi
  firmware is `raspberrypiWirelessFirmware`, the package NixOS itself adds
  for Pi boards, not all of linux-firmware.
- Both links use a random MAC address on each connection and send no
  hostname over DHCP (`nixos.nm`).
- The Pi has no battery-backed clock. It sets its clock over NTP from
  Cloudflare's IP addresses, which work before DNS does (DNS over HTTPS
  needs a correct clock). Until then, Tailscale cannot log in.
- Joins the tailnet as `ficus` and advertises itself as an exit node.
  Tailnet devices that pick it send their internet traffic out through the
  home connection.
- SSH (key-only) is open on the LAN and the tailnet. It needs no public IP:
  `ssh root@ficus.taile30f2a.ts.net` goes over Tailscale, through a relay
  when there is no direct path. The LAN stays open so that you can still get
  in when Tailscale is down.

### Adding a Wi-Fi network

While ficus is reachable (over Ethernet or another known Wi-Fi network),
let nmcli ask for the password, so that it stays out of your shell history:

```sh
ssh -t root@ficus.taile30f2a.ts.net nmcli --ask device wifi connect "'<ssid>'"
```

The profile is kept in `/etc/NetworkManager/system-connections`
(persisted), so it survives reboots. List saved networks with
`nmcli connection show` and remove one with `nmcli connection delete <name>`.

### USB console

Where ficus knows no network, plug a computer into the Pi's USB-C port
(the same cable powers the Pi). The Pi shows up as a serial port, with a
login prompt that asks for root's password. From Linux (the port belongs to
root and the `dialout` group, which no account here is in):

```sh
sudo nix run nixpkgs#tio -- /dev/ttyACM0
```

Press Enter for the prompt, log in as root, add the local Wi-Fi with
`nmcli --ask device wifi connect "<ssid>"`, then unplug and use SSH as usual.
The Pi 4 wants up to 3 A at 5 V; a laptop port gives less, which is usually
enough for ficus with nothing plugged into its USB ports [unverified].

## Storage

The microSD card, laid out by `_disko-layout.nix`:

| Partition | Mounted at | Holds |
| --- | --- | --- |
| 1, FAT, 1 GiB | `/boot` | Pi firmware, `config.txt`, U-Boot, the extlinux menu, kernels |
| 2, btrfs | `/nix` (`@nix`), `/persist` (`@persist`) | the store; kept state |

- The partition table is GPT with a hybrid MBR, which lists partition 1 as
  active FAT32. Pi 4 boot EEPROMs older than September 2020 read only an MBR;
  later ones read GPT too, so the card boots on either.
- `/` is a tmpfs (`nixos.ephemeral-root`).
- Kept state: the SSH host keys, the age key, `machine-id`, the UID map, the
  systemd state (it includes timesyncd's saved clock; the Pi has no
  real-time clock), `/var/log`, and the Tailscale identity.
- The firmware files come from nixpkgs' SD image and are written once, when
  the card is formatted. They are not updated afterwards, as with the SD
  image. The Pi 4's boot EEPROM is separate.
- The boot menu keeps 5 generations. Each kernel takes about 100 MB of the
  boot partition.
- No disk encryption: nobody could type the passphrase after a power cut
  while you are away, when the exit node is needed.

## Deploy

```sh
os-switch ficus root@ficus.taile30f2a.ts.net
```

Your machine evaluates the config and the Pi builds it. Everything it needs
except generated config files comes from cache.nixos.org.

## Recovery

- **A generation that does not boot:** U-Boot shows the generation menu on
  HDMI for a few seconds. Pick the previous generation with a USB keyboard.
- **Anything else:** flash the card again (below). The Pi gets a new age key
  and new SSH host keys, and joins the tailnet as a new node: remove the old
  one in the admin console. The auth key in the secrets file was used at the
  first join, so make a new one first and replace `tailscale_key` with
  `sops-update admin profiles/hosts/ficus/secrets/ficus.yaml`.
- **Reading its logs without the Pi:** the journal is kept on the card. Put
  the card in cedrus, then:

  ```sh
  sudo mount -o ro,subvol=@persist /dev/disk/by-partlabel/disk-sd-root /mnt
  sudo journalctl -D /mnt/var/log/journal -b --no-pager -u tailscaled -u tailscaled-autoconnect
  sudo umount /mnt
  ```

## Install

You need a microSD card (16 GB or more), the card reader on cedrus and an
Ethernet cable. The Pi needs no monitor or keyboard. Run everything from the
flake root on cedrus, after cedrus runs a generation with
`boot.binfmt.preferStaticEmulators` (`profiles/hosts/cedrus/binfmt.nix`).

1. **Tailscale auth key.** In the Tailscale admin console, open
   *Settings → Keys* and generate an auth key. Leave *Reusable* and
   *Ephemeral* off. The key is used only for the first join; after that, the
   node's identity is kept in `/var/lib/tailscale`.
2. **Secrets file.** Create it; only the admin key can read it at this point
   (`.sops.yaml`):

   ```sh
   sops-update admin profiles/hosts/ficus/secrets/ficus.yaml
   ```

   Add two lines, then save:

   ```yaml
   tailscale_key: tskey-auth-…
   root-password: <hash from `mkpasswd -m yescrypt`>
   ```

   Use a long password that you use nowhere else: the card is not
   encrypted, so whoever takes it can try to crack the hash offline.
   `os-flash` stops while `root-password` is missing. Stage the file with
   `git add`.
3. **Flash.** Insert the card. `os-flash` completes the removable disks with
   Tab. Then run:

   ```sh
   os-flash ficus /dev/sdX
   ```

   The command does the following:

   1. Checks the disk: whole, USB or SD/MMC, nothing mounted.
   2. Asks you to type the disk's name.
   3. Makes ficus's age key on a tmpfs and grants it access to the secrets.
   4. Formats the card, with no further question: the disk name you typed
      is the only confirmation.
   5. Installs the system, then copies the key onto the card.

   The aarch64 parts build on cedrus under emulation; everything else comes
   from the cache.

   The install activates the new system inside the card once, where its
   storage is not yet bind-mounted. Expect "generate-pq-age-key:
   /var/lib/sops-nix is not mounted", "cannot read keyfile" and "Activation
   script snippet ... failed" lines: the card is set up at its first boot.
   It is done when `os-flash` prints "Flashed ficus onto ...".
4. **Boot.** Put the card in the Pi, connect Ethernet and power it on.
5. **Check.**

   ```sh
   ssh root@ficus.taile30f2a.ts.net 'findmnt / /boot /nix /persist; systemctl --failed; tailscale status'
   ```

   You should see:

   - `/` as a tmpfs
   - `/boot` as vfat
   - `/nix` and `/persist` as btrfs subvolumes
   - no failed units
   - ficus online in the tailnet

   If ficus does not show up in the tailnet, find its LAN address in your
   router's DHCP list and use `ssh root@<ip>`. It sends no hostname and
   uses a new random MAC address on each boot, so look for the unnamed
   device that appeared last.
6. **Approve.** In the admin console, open ficus. Under
   *Edit route settings*, turn on *Use as exit node*. Use
   *Disable key expiry* too, so that the node does not drop off the tailnet
   after 180 days.
7. **Try the exit node** from a client with `tailscale set --exit-node=ficus`.
   Your public address should be the home one. Turn it off again with
   `tailscale set --exit-node=`.
8. **Commit** `.sops.yaml` and the secrets file.
