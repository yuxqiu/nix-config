# Runbook

Operational commands for building, checking, and running this flake's hosts. To set up a new machine, follow the README section "Setting up a machine".

## Build check

From the flake root:

```sh
nix build .#nixosConfigurations.cedrus.config.system.build.toplevel --no-link --print-out-paths
```

Do not activate configurations on the user's behalf.

### Host names

The flake name, the runtime hostname, and the login user differ:

| Profile directory and NixOS output | Runtime hostname | Login user |
| --- | --- | --- |
| `cedrus` | `pc` | `yuxqiu` |
| `dracaena` | `snowflake` | `snowflake` |
| `ficus` | `ficus` | none (root over SSH) |

### Apply a configuration manually

To apply manually, name the host's output:

```sh
os-switch cedrus
os-switch dracaena root@snowflake.taile30f2a.ts.net
os-switch ficus root@ficus.taile30f2a.ts.net
```

`os-switch` passes every argument after the host, the optional `user@host` target and its own flags (`--boot`, `--build-on`) to nh unchanged. For example: `os-switch cedrus --ask -- --show-trace`.

`--boot` makes the new generation the boot default without activating it (`nh os boot`); it takes effect at the next reboot. Use it for a change that must not happen on a live system, such as moving kept files between bind mounts and symlinks:

```sh
os-switch dracaena root@snowflake.taile30f2a.ts.net --boot
ssh root@snowflake.taile30f2a.ts.net systemctl reboot
```

`os-switch`, `os-install`, `os-flash`, `os-bootstrap` and `os-spec` tab-complete in zsh and bash: hosts from `profiles/hosts/` (run from the flake root), targets from your ssh hosts or (`os-flash`) removable disks, then their flags.

For a remote target, cedrus evaluates and the target builds by default (`nh os switch --build-host <target> --target-host <target>`). `--build-on` right after the target picks another strategy:

| Command | Evaluated | Built | What runs |
|---|---|---|---|
| `os-switch <host> <target>` | cedrus | target | nh `--build-host` + `--target-host` |
| `… --build-on remote` | target | target | `nix flake archive --to ssh-ng://<target>` uploads the flake and every input (fetched here first, private ones included), then the target runs `nix run path:<nixpkgs>#nh -- os switch path:<flake> -H <host>` |
| `… --build-on local` | cedrus | cedrus | nh `--target-host`; the closure is copied over |

```sh
os-switch dracaena root@snowflake.taile30f2a.ts.net --build-on remote
```

- The default fails with `cannot add path '…' because it lacks a signature by a trusted key` if evaluating the host builds a package that no trusted cache has signed: Nix builds it on the target and cedrus refuses the unsigned copy. Use `--build-on remote` then. Check what evaluation builds with `nix eval --raw --option trace-import-from-derivation true .#nixosConfigurations.<host>.config.system.build.toplevel.drvPath`; for dracaena it builds nothing.
- `--build-on local` for an aarch64 host builds under QEMU emulation on cedrus (`profiles/hosts/cedrus/binfmt.nix`): anything not on cache.nixos.org builds several times slower. The closure is not kept on cedrus, so the first local build after cedrus's weekly garbage collection fetches the whole closure again.
- `os-install` takes nixos-anywhere's own `--build-on`. Its default (`auto`) builds on cedrus, under emulation for an aarch64 host, and copies the system over; `--build-on remote` evaluates on cedrus and builds on the target, like the `os-switch` default.

### Harmless warnings when cedrus evaluates and the target builds

The `os-switch` default and `os-install --build-on remote` print two warnings. Both are harmless. nh builds with `nix build --store ssh-ng://root@<host> --eval-store auto`.

- `ignoring the client-specified setting 'store' …`:
  - The client forwards every overridden setting to the daemon it talks to (Nix 2.35.6 `remote-store.cc:137`). Here that daemon is the local daemon used as the eval store.
  - That daemon refuses restricted settings from untrusted users (`daemon.cc:294`).
  - The client itself still uses `--store`.
  - Reproduce with `nix store info --store daemon`. Upstream: NixOS/nix#13681.
- `don't know how to build these paths: …drv`:
  - `printMissing` (`libmain/shared.cc:106`) lists paths that the build store reports as unknown.
  - This happens before the derivation is copied to the remote.
  - Upstream calls it benign: NixOS/nix#8052.

### Build-check the ARM host

Build dracaena on dracaena without activating it:

```sh
os-switch dracaena root@snowflake.taile30f2a.ts.net --dry
```

nh's `--dry` builds and shows the package diff, then stops before activation. To build on cedrus instead (under emulation): `nix build .#nixosConfigurations.dracaena.config.system.build.toplevel --no-link --print-out-paths`.

## Pinned packages

`multiverse.lock` (nixpkgs-multiverse's lock format) lists nixpkgs packages taken from an older nixpkgs revision because cache.nixos.org lacks nixpkgs' build of them (it failed, or Hydra did not build it); why each is pinned is in DECISIONS. A pin's name is the package's attribute path (`opencode`, `pkgsStatic.qemu-user`). `os-update` runs `prune-pins` after `nix flake update`: it removes every pin whose nixpkgs build, at the new lock, is on cache.nixos.org for each host system it is available on, and prints why it keeps the others. It exits non-zero without changing anything when cache.nixos.org cannot be reached.

`mvs` is the multiverse's CLI: `nix shell --inputs-from . multiverse#mvs`. Run it from the flake root (it reads and writes `./multiverse.lock`).

To pin a package `<attr>` that cache.nixos.org lacks (find them with `nix build <host toplevel> --dry-run`: a nixpkgs package under "will be built" whose derivation equals `nix eval --raw nixpkgs/<locked rev>#<attr>.drvPath`):

1. Confirm the failure and find the last good build: `nix shell nixpkgs#hydra-check -c hydra-check --channel unstable --arch x86_64-linux <attr>` (and `--arch aarch64-linux`). Note the failing build's link for DECISIONS. A failure caused by a dependency shows as "Dependency failed"; its build page names the dependency.
2. Get the store path of the newest build of that version Hydra finished: `mvs path <attr>@<version>`. The index steps back past builds that failed, so this is a cache hit. If no build of that version is proven cached, it says so and lists the versions that have one: pick the newest of those.
3. Find the newest revision that builds exactly that path. `<first>` is the first date of the version's run, from `mvs query when <attr> <version>`:

   ```sh
   nix eval --raw --impure --expr '
   let
     attr = "<attr>"; target = "<store path from step 2>"; first = "<first>";
     mv = (builtins.getFlake (toString ./.)).inputs.multiverse.lib.mkMultiverse { system = "x86_64-linux"; };
     builds = r: let o = builtins.tryEval (mv.at r.rev).${attr}.outPath; in o.success && o.value == target;
     hits = builtins.filter builds (builtins.filter (r: r.date >= first) mv.revisions);
   in if hits == [ ] then throw "no revision builds ${target}" else (builtins.elemAt hits (builtins.length hits - 1)).rev'
   ```

4. Add the pin by hand (`mvs lock add` takes the newest revision shipping the version, which is the failing build). `mvs --json query rev <rev>` gives the `rev`, `label` and `date`:

   ```json
   "<attr>": { "rev": "<40-char rev>", "label": "<label>", "version": "<version>", "date": "<date>" }
   ```

   under `pins` in `multiverse.lock`, then check that `mvs lock status` reads it.

   The index has no entries for attributes inside a package set (`pkgsStatic.qemu-user`), so steps 2 and 3 don't apply to them. For those, take the newest revision of `mv.revisions` whose output of the attribute is on the cache (`curl -s -o /dev/null -w '%{http_code}' https://cache.nixos.org/<hash>.narinfo` answers 200). `readLock` accepts only revisions in the index.
5. Record the pin, the failing Hydra build and the revision chosen in DECISIONS.
6. Build-check: every use of `pkgs.<attr>` now gets the pinned build. A package from a flake input sees the overlay only when the input builds it from the `pkgs` it is given (its module's `package` default or its overlay); one built from the input's own nixpkgs import (`inputs.<x>.packages.<system>`) does not. Check with `nix-store -q --references` on its derivation that the pinned version is the one used. When nixpkgs builds it again, `os-update` removes the pin.

## Formatting and lint checks

The flake snapshots Git-tracked files. Add new source and policy files with `git add` before you run these checks. None of the commands in this section activates a configuration.

### Run the fast lint checks

Run the fast checks separately from the full host builds:

```sh
nix build .#checks.x86_64-linux.formatting \
  .#checks.x86_64-linux.deadnix \
  .#checks.x86_64-linux.statix --no-link
```

- `formatting` checks Nix files with the same nixfmt engine that the formatter uses.
- `deadnix` rejects unused bindings. It allows unused function arguments and module argument patterns.
- `statix` uses `statix.toml`. That file disables only `repeated_keys`, to allow separate assignments that share an attribute-path prefix. All other Statix rules stay enabled.

No hosted CI workflow is configured.

### Run all checks for the current platform

`nix flake check` still runs the host-build checks for the native system. To run all checks for the current platform, including its full host build, with build logs:

```sh
nix flake check -L
```

`nix flake check --no-build` evaluates and validates the outputs without building the check derivations. It does not execute the lint checks.

### Evaluate every platform

Evaluate outputs for every declared platform without attempting foreign-platform builds:

```sh
nix flake check --all-systems --no-build
```

### Run checks for another platform

To execute the checks, run `nix flake check -L` on a machine that matches the platform:

- ARM Linux includes the `nixos-dracaena` host check.
- ARM macOS currently has only the three lint checks.

From another platform, select a check explicitly and supply a compatible remote builder. For example:

```sh
nix build .#checks.aarch64-linux.nixos-dracaena --no-link -L \
  --builders 'ssh://root@snowflake.taile30f2a.ts.net aarch64-linux'
```

- The remote-builder command requires SSH access for the Nix daemon. An interactive user SSH login alone does not give that access.
- `nix flake check --all-systems -L` attempts all check builds. It therefore needs builders for every required platform.
- `--all-systems` does not provide emulation. Darwin checks need a Darwin builder.

### Expected warning: `unknown flake output 'modules'`

This warning is expected, and it is not a failed check. `flake-parts` provides this generic output for the repository's module exports, but Nix's built-in checker does not recognize its schema. Keep the output.

## Secrets (sops, post-quantum age keys)

Every recipient is a post-quantum age key (`age1pq1…`, hybrid ML-KEM-768 + X25519). sops wraps the data key separately for each recipient. One classic key in a rule therefore silently drops the post-quantum protection. `sops-update-key` refuses classic keys.

### Where the keys live

- **Hosts:** each host has its own key at `/var/lib/sops-nix/key.txt` (a kept directory with an ephemeral root, so it is at the same path under the persistent filesystem), with the public key next to it as `key.txt.pub`. The README's *Setting up a machine* makes it before the first boot: `os-install` makes it on a tmpfs on the installing machine and copies it onto the new system; `os-bootstrap` makes it on the machine itself. Both grant it access to the host's secrets. If the key is still missing at activation, `modules/base/nixos/sops.nix` generates one (on a host with an ephemeral root only while `/var/lib/sops-nix` is mounted), which then needs `sops-update-key add` before the host can decrypt.
- **Admin key:** a Proton Pass custom item in vault `sops` with title `age-admin`. Its hidden field `key` holds the `AGE-SECRET-KEY-PQ-1…` line.
  - When you give `admin`, the helpers stream the key to sops with `pass-cli item view`.
  - The key is never written to disk.
  - The helpers log out of Proton Pass on exit.

### Edit secrets and change access

A key argument is one of these:

- `admin`
- a local identity path, read with sudo when needed
- `[user@]host:/path`, which makes sops run on that host

```sh
sops-update admin profiles/hosts/<host>/secrets/<host>.yaml           # edit (or create)
sops-update-key add admin root@<host>:/var/lib/sops-nix/key.txt <file>  # give a key access
sops-update-key remove admin <key> <file>                              # take it away
sops-update-key replace admin <new key> <file>                         # swap the key named after the file (e.g. &cedrus), one re-encryption
```

`sops-update-key` does the following:

1. It changes only the `.sops.yaml` rule whose `path_regex` matches `<file>`.
2. It names a new key after the file: `<host>.yaml` gives `&<host>`.
3. It runs `sops rotate` and `sops updatekeys`, so the file gets a new data key.

If re-encryption fails, `sops-update-key` restores `.sops.yaml`.

### Create the admin key (once)

The key exists: vault `sops`, item `age-admin`, hidden field `key`.

To recreate it, generate the key in memory and pipe the item as JSON. The key then never appears in a command line:

```sh
d=$(mktemp -d -p "$XDG_RUNTIME_DIR")
age-keygen -pq -o "$d/admin.txt"
jq -Rs '{title: "age-admin", note: "", sections: [{section_name: "age",
    fields: [{field_name: "key", field_type: "hidden", value: .}]}]}' "$d/admin.txt" \
  | pass-cli item create custom --vault-name sops --from-template -
pass-cli item view --vault-name sops --item-title age-admin --field key | age-keygen -y  # its public key
rm -r "$d"
```

### Tests

Two checks cover the secrets tooling. Proton Pass is a fake in both.

- `nix build .#checks.x86_64-linux.sops-pq` covers:
  - key generation and ordering
  - the helpers in every key mode
  - refusals
  - `os-install` with a fake nixos-anywhere
- `.#checks.x86_64-linux.sops-pq-install` covers:
  - a real nixos-anywhere disko and install
  - booting the installed disk
  - `os-bootstrap` on an existing NixOS, then its first switch to the flake

## xray TUN (cedrus)

cedrus has Xray only in the `proxy` specialisation (`profiles/hosts/cedrus/xray.nix`). In it, all traffic goes through the proxy; outside it, Xray is not installed. A reboot starts without it.

Xray reads two configs, in this order:

1. the sops `xray.json`
2. the Nix-generated `xray-tun-tail.json`, which sets TUN `xray0`, gateway `198.19.0.1/30`, FakeDNS pool `198.18.0.0/16`, and outbound `dns-out`

A later file replaces `dns` and `routing` whole. These two settings therefore stay in the sops config:

- `dns.servers` starts with `"fakedns"`, followed by the existing real servers. Xray skips FakeDNS for its own lookups (routing, outbound addresses). Only queries through `dns-out` get fake IPs.
- `routing.rules` starts with `{"type": "field", "inboundTag": ["tun"], "port": 53, "outboundTag": "dns-out"}`.

The tags `tun` and `dns-out` are defined in `profiles/hosts/cedrus/xray.nix`.

Xray refuses to start (it would leak DNS) when a `dns.servers` entry resolves through the system resolver: `localhost`/`127.0.0.1` (dnscrypt-proxy), an empty server list, or a `+local` DoH URL with a hostname (Xray `proxy/tun/README.md`, "SYSTEM DNS ON LINUX"). Use upstream IP addresses.

```sh
os-spec          # list: base and proxy, * marks the active one
os-spec proxy    # enter until reboot (switch-to-configuration test)
os-spec base     # leave: stops Xray, removes xray0 with its routes and DNS
ip route show dev xray0; resolvectl status xray0   # in proxy: four /1 routes, DNS 198.19.0.2, ~.
```

`os-switch` in `proxy` builds the new generation as the boot default (base) and enters its `proxy` again. A plain `nh os switch` would make `proxy` the boot default.

In `proxy`, a fake IP stays valid until one of these happens:

- 65535 newer domains evict it.
- Xray restarts. The pool is in memory.

Xray adds the routes and per-link DNS itself at start, so a restart (e.g. a sops change) restores them.

VM test of all of the above, including `os-switch` in `proxy`, a reboot, and plain `nh os switch` making `proxy` the boot default (about a minute):

```sh
nix build -L --no-link .#checks.x86_64-linux.xray-proxy-specialisation
```

## NetworkManager connections blocked by OpenSnitch

1. In OpenSnitch, read the blocked event's destination, protocol, and port before you decide which traffic to permit.
2. Check the current DHCP server and sockets without reconnecting the interface:

   ```sh
   nmcli -f GENERAL.DEVICE,IP4.GATEWAY,DHCP4.OPTION device show
   ss -uapn
   NetworkManager --print-config
   busctl get-property org.freedesktop.NetworkManager \
     /org/freedesktop/NetworkManager org.freedesktop.NetworkManager \
     ConnectivityCheckEnabled
   journalctl -u NetworkManager -u opensnitchd --since today --no-pager
   ```

3. If the blocked endpoint matches the DHCP traffic described below, allow DHCP traffic in OpenSnitch.

How to recognize DHCP traffic:

- The configured internal DHCP client sends traffic as NetworkManager itself.
- UDP from client port 68 to the current DHCP server port 67 is DHCPv4.
- Normal lease renewal defaults to halfway through the lease ([RFC 2131](https://www.rfc-editor.org/rfc/rfc2131.html#section-4.4.5)).
- Disabling connectivity checks does not disable DHCP.

Caveats:

- An IP-specific rule must change when the DHCP server changes.
- Blocking renewals can eventually cause loss of the leased address.
- The current OpenSnitch UI database is in memory, so its events are not available as an on-disk SQLite database.
- Journal rule messages identify the application but may omit the destination.
- Root socket ownership and `/var/lib/opensnitch/rules` inspection may need sudo.

## Rex

The Rex server runs as the user service `rex` on cedrus and dracaena and listens on the host's tailnet address, port 7297. On cedrus it runs only while the user is logged in (no lingering); on dracaena `snowflake` lingers, so it runs from boot. The phone (signed in to Tailscale as the node owner) connects to:

```text
http://cedrus.<tailnet>.ts.net:7297
```

Check the server and who is connected:

```sh
systemctl --user status rex
journalctl --user -u rex
rex client ls
```

A switch never restarts a running server (a restart ends every session). After a Rex update, restart it when ready:

```sh
systemctl --user restart rex
```

Update Rex to the current stable release with `nix flake update rex`.

### One-time cleanup: Paseo data

Paseo is removed. After applying each host, delete its kept data, logged in as the host's user. Only the kept copies on the persistent storage matter; everything else resets at boot.

cedrus:

```sh
sudo rm -rf "/disk/home/$USER/.paseo" "/disk/home/$USER/.config/Paseo"
```

dracaena:

```sh
sudo rm -rf "/persist/home/$USER/.paseo"
```

## On-demand firewall ports

`firewall-port` (cedrus) opens a port that a module declared in `networking.firewall.onDemandPorts`, until `close`, a reboot or a firewall reload. Run it with no arguments to see every entry and whether it is open. Tab completes entry names and actions.

```sh
firewall-port localsend open
firewall-port all close
```

To add an entry, set `networking.firewall.onDemandPorts.<name> = { tcp = [ ... ]; udp = [ ... ]; interfaces = [ ... ]; }` in the app's NixOS module (no `interfaces`: every interface).

## FluxCast (cedrus)

Cast to a Miracast TV:

```sh
firewall-port fluxcast open    # accept TCP 7236 on Wi-Fi Direct interfaces
fluxcast                # pick the monitor and the TV; NetworkManager asks for the admin password
firewall-port fluxcast close
```

`fluxcast --doctor` lists what it can use. Warnings about `xrandr` and wpa_supplicant D-Bus access are expected: they are for X11 and for the `wpas` backend, which this setup doesn't use. `dnsmasq` must show `ok`; without it FluxCast refuses to cast. `--wfd-uibc` (TV input back to the laptop) also needs TCP 7239, which its `onDemandPorts` entry doesn't open.

## Axel (cedrus)

Run `axel` in a Rex terminal. The first run asks for the first agent's name. `axel doctor` checks Rex, the keystore and the database. State is kept in `~/.axel` and `~/.config/axel`.

Update with `nix flake update axel`. Don't use `axel update`: it pipes the upstream install script to `sh`. If the build fails in `postPatch` with a `--replace-fail` error, upstream changed the release-check code: read the new `crates/tui/src/updates.rs` and adjust the substitution in `modules/dev/ai/axel.nix`.

On a low-memory build machine, build axel by itself before the toplevel, so rustc and the evaluator don't run out of memory together:

```sh
nix build --impure --no-link --expr 'let f = builtins.getFlake (toString ./.); in builtins.head (builtins.filter (p: (p.pname or "") == "axel") f.nixosConfigurations.cedrus.config.home-manager.users.yuxqiu.home.packages)'
```

## SSH host aliases

The SSH module uses the `tailnet` keys directly as aliases: `cedrus` and `dracaena`. Each entry sets only the destination hostname. The aliases set no `User`, so supply the login user on the command line:

```sh
ssh snowflake@dracaena
ssh root@dracaena
```

To inspect resolution without connecting:

```sh
ssh -G root@dracaena
```

## Backup checks and recovery

Both Restic jobs run `restic check` after a successful backup and retention pruning.

- `restic check` checks repository structure and references. It does not read and verify every stored data pack.
- The home job keeps its daily schedule. The iPhone job stays manual.
- No custom health timer or last-success file is maintained.

Failures appear in the service status and journal:

```sh
systemctl status restic-backups-home.service
journalctl -u restic-backups-home.service
```

For the iPhone job, use `restic-backups-ios.service`.

### Restore a home file into a separate directory

The generated `restic-home` wrapper supplies the configured repository, the root-readable password file, and the rclone configuration.

On a recovery machine, first restore this configuration and decrypt its sops secrets. The decryption key and the backup credentials must be available independently of the machine being recovered.

1. List snapshots and their stored paths:

   ```sh
   sudo restic-home snapshots
   sudo restic-home ls SNAPSHOT_ID
   ```

2. Restore relative to the stored Documents directory, with content verification enabled. Replace `SNAPSHOT_ID` and `example.txt` with values from the listing:

   ```sh
   restore_dir="$(mktemp -d "$HOME/restic-restore.XXXXXX")"
   sudo restic-home restore "SNAPSHOT_ID:$HOME/Documents" \
     --target "$restore_dir" --include /example.txt --verify
   ```

   The restored file is `$restore_dir/example.txt`.

3. If the original still exists, compare it before you copy anything back:

   ```sh
   cmp "$HOME/Documents/example.txt" "$restore_dir/example.txt"
   ```

For the iPhone repository, use `restic-ios`. Select the stored subdirectory that `sudo restic-ios ls SNAPSHOT_ID` shows. Restoring an existing phone snapshot does not require mounting the phone.

## DMS

### Update the DMS inputs

The DMS shell, greeter, plugin registry, and search inputs use the canonical `duxlabs-dev` repositories. Update those inputs together when you follow upstream changes:

```sh
nix flake update dms dank-greeter dms-plugin-registry danksearch dankcalendar
```

The upstream Home Manager module writes settings and plugins under `~/.config/dms/`. Service restart triggers use the generated settings and plugin settings files there.

### Check after applying

After applying the configuration, check the bar calendar, plugins, search, and greeter in the live desktop session. Build checks need no activation.

### Calendar

- The built-in bar calendar does not require Dank Calendar for month navigation.
- Dux Calendar is installed through the `dankcalendar` input, with its systemd service disabled.
- To start it, use the app launcher or run `dcal`. The bar connects once the backend is running.
- No calendar autostart entry is declared.
- `enableCalendarEvents = false` disables the optional khal dependency.

Local calendar tasks use `~/.config/niri-calendar-todo/tasks.json`. At pinned DMS revision `203b136`:

- Task creation saves locally without dcal.
- The widget hides saved tasks when neither dcal nor khal is available. This upstream display issue has not been patched.

### Island calendar keyboard focus

If typing in the island calendar goes to the previously focused terminal, use one of these:

- Let the hover preview collapse, then click the island before it hover-opens.
- Run `dms ipc call island open home`. It opens the island with keyboard focus.

At revision `203b136`, hovering sets no keyboard request, and clicking the task field does not give the island keyboard focus. This problem is separate from dcal availability. No focus patch is installed.

### Dux API connections

Dux API connections stay enabled by the user's choice. Dux's registry-disable policy controls plugin and theme registries. It does not cover every release or preview API request. No API-blocking firewall rule is configured.

### Launcher

The native launcher default is Focus, configured by `launcherEnterAction = "focus"`. The UI control is Settings → Launcher → Search → Default action → Focus.

- Enter focuses the first matching running app window, or launches the app if none exists.
- Ctrl+Enter forces a new launch.

The niriWindows plugin, its individual-window search, and its `!!` filter are removed.

### Window rules

The Dux 2.0 app ID is `dev.duxlabs.shell`. The existing wallpaper, bar, and island rules match layer namespaces. Those namespaces stay `quickshell`, `dms:bar`, and `dms:dankisland` respectively.

### Screenshots

Run `dms screenshot` for Dux's region selector:

- Hover over an open Dux popout to target its bounds, then press Ctrl+C. This captures to the clipboard without saving an image file.
- Drawing a region and pressing Ctrl+C also works.
- The existing Mod+P binding invokes niri's screenshot tool, which is separate.

Quick Capture 5.7.0 also uses `dms screenshot`, but it keeps external post-processing commands. Keep these dependencies:

- ImageMagick, for conversions, crops, blur, and metadata stripping
- img2pdf, for PDF export
- Tesseract, for OCR
- ZBar, for QR scanning

## Nautilus previews

`services.gnome.sushi.enable` installs Sushi and registers its D-Bus service. After applying:

1. Select a file in Nautilus.
2. Press Space to preview it.
3. Press Space again to close the preview.

Niri opens the preview floating, through an exact `org.gnome.NautilusPreviewer` app-ID rule.

## OpenCode

OpenCode 2 notification preferences use `programs.opencode.cli`.

- `mutableSettings` preserves the app-owned `~/.config/opencode/cli.json`.
- Home Manager writes `home-manager-cli.json` and exports its JSON through `OPENCODE_CLI_CONFIG_CONTENT`.
- Server settings move to `home-manager.json`, selected by `OPENCODE_CONFIG`.

After applying, start a fresh login session so that launches receive the new variables.

Expected Stylix warnings:

- Stylix still sets the ignored `programs.opencode.tui.theme`. Its OpenCode warning stays, by the user's choice.
- Stylix's deprecated Rofi font assignment can also warn, even with `programs.rofi.enable = false`. Home Manager generates no Rofi package or config in this configuration.

## Feynman and acpx

- Feynman: `feynman model login` once, then `feynman lit "topic"`. Optional: `feynman alpha login` for alphaXiv. Start it in a project folder: it creates `outputs/`, `papers/` and `notes/` there.
- acpx: `acpx claude exec "prompt"` for one run; `acpx codex sessions new`, then `acpx codex "prompt"` for a session. It uses each agent's existing login. Set up here: `claude`, `codex`, `antigravity`, `opencode`, `devin`.

## Commit generation

`opencodecommit` reports `opencodecommit: using provider/model` before every attempt. If Git rejects a generated commit, `opencodecommit` prints the original generated message after Git's diagnostics, for manual reuse.

To select a specific model:

```sh
OPENCODECOMMIT_MODEL=provider/model opencodecommit
```

## Hunk GitHub reviews

`modules/dev/ai/hunk.nix` installs Hunk and its agent review skill on `cedrus`. It also loads the upstream [hunk-gh-review extension](https://github.com/phl28/hunk-gh-review) from `packages/hunk-gh-review.nix`, pinned to stable v0.1.0. No custom Markdown exporter or F9 export action is installed. The user explicitly chose upstream functionality only.

### Review a GitHub PR

After applying, open a new Hunk session.

For a checkout-free GitHub PR review with an explicit target:

```sh
gh auth status
gh pr diff 123 --repo owner/repo | GH_PR_NUMBER=123 GH_PR_REPO=owner/repo hunk patch -
```

For a local branch with an open PR, `hunk diff` can infer that PR through gh. Inline locations must match the PR diff.

| Key | Action |
| --- | --- |
| `c`, then `Ctrl+S` | Add and save a comment |
| `S` | Confirm the PR, then submit Comment / Approve / Request changes |
| `T` | Open PR threads and keyboard navigation |
| `Ctrl+R` | Reply to the selected GitHub thread |

- `Ctrl+R` is configured explicitly, because the extension's default `R` conflicts with Hunk's own note-reply command.
- Extension actions are also reachable through the Extensions menu.

### What the extension syncs

- The GitHub extension reads human notes and clears notes after submission.
- GitHub threads refresh on review load and reload, and after replies and submissions.
- GitHub threads appear in the threads pane. They do not become editable local notes.
- The extension does not continuously synchronize remote edits and deletions, pending drafts, or file-reviewed markers.

No review was posted during verification. An isolated PTY used stubbed gh responses to check the submit and reply dialogs, then cancelled both.

### Declarative loading

Hunk's config declares `[extensions].paths`, pointing directly at the extension directory in the Nix store. On 0.23.0 this matters:

- Discovery skips a single symlinked folder.
- Recursive Home Manager file links expose a separate host React import-resolution issue.

The explicit store path passed real extension-loading and thread-rendering checks.

- Hunk supplies React and OpenTUI. The package does not install a second copy.
- `hunk extension list` lists managed CLI installs. It does not list this configured path.

Preview stable release updates with:

```sh
nix-update-git check packages/hunk-gh-review.nix
```

### Local comment export

From the reviewed repository root, while the Hunk window stays open:

```sh
hunk session comment list --repo "$PWD" --type all > /tmp/hunk-review.txt
hunk session comment list --repo "$PWD" --type all --json > /tmp/hunk-review.json
```

- `--type all` includes human and agent comments. Without it, the command selects live agent comments.
- If multiple sessions match, use an explicit ID from `hunk session list` instead of `--repo`.

Inspect the text before you optionally publish it as a single review body:

```sh
gh pr review 123 --repo owner/repo --comment --body-file /tmp/hunk-review.txt
```

This command creates one review body, not inline GitHub comments. See the [GitHub CLI review manual](https://cli.github.com/manual/gh_pr_review).

## vm-run

- Templates: `vm-run templates` (agent, forge, offline, untrusted).
- Completion (zsh, bash): Tab completes subcommands, templates, VM ids (running ones for `attach`/`mount`/`umount`), mapped names and directories. To see what it offers: `vm-run __complete <words…> ""` (one line per candidate, `value<TAB>description`; `@dirs` means a directory).
- Agent session on a project: `vm-run agent -p ~/proj` (own store image).
- Agent session on this flake with the host store: `vm-run forge -p ~/.dotfiles`; a `nix build` there reuses what the host has built. Paths the host garbage-collects during a run disappear from the guest.
- SSH agent in one session: `vm-run agent -A -p ~/proj` or `vm-run attach -A <id>` (e.g. to `git push` from the guest). sshure asks in that terminal before each signature; answer no to any prompt you did not cause. Without `-A` no session gets the agent. Fails at once if `SSH_AUTH_SOCK` is not a socket.
- Size per run: `--cpus N --mem 12G` (not exactly 2G on x86_64: microvm.nix issue #171).
- Backend: each host names one in its `profiles/hosts/<host>/vm-run.nix` (`programs.vm-run.backend = "qemu"`, the files in `modules/virtualization/vm-run/_backends/`), plus its guest settings in `programs.vm-run.guest` (cedrus: `microvm.cpu = "Skylake-Client-v4"`). The QEMU backend needs `/dev/kvm`; without it a run fails at start.
- Changing networks: the destination filter is made from the host's routes when a VM starts. Stop VMs before changing Wi-Fi, VPNs or routes and start them again; a LAN joined while a VM runs is blocked only where a fixed non-public range covers it.
- Agent logins: `agent` and `forge` share the storage `agent` (`~/.local/share/vm-run/storage/agent`), separate from the host's logins. Log in once inside a VM (`claude`, `codex login --device-auth`, `opencode auth login`, …); later runs keep it. Reset: delete that directory while no agent/forge VM runs.
- Map or unmap a directory in a running VM: `vm-run mount [--ro] <id> DIR [NAME]`, `vm-run umount <id> NAME` (refused while a guest process uses it).

## Agent skills

`modules/dev/ai/skills.nix` installs every skill into each agent's skills directory:

- A module adds a source with `skills.sources.<name> = "<directory>"`. Each subdirectory of it that holds a `SKILL.md` is one skill, named after the subdirectory.
- An agent's module adds the directory it reads with `skills.destinations.<agent> = "<path under $HOME>"`. `~/.agents/skills` is always one of them.
- All skills are linked into one store directory at build time, never read during evaluation. The build fails if two sources have a skill with the same name, or a source has no skill.
- Each destination stays a real directory with one link per skill, so an agent can add its own skills there (Codex writes `~/.codex/skills/.system`).

### One-time cleanup before the first switch with one link per skill

Generations before 2026-12-01 linked each file inside a real directory per skill. Activation moves each such directory aside to `<skill>.hm-bak` (the `force` + `backupFileExtension` rule in `modules/base/nixos/base.nix`) and links the skill in its place, so every destination would keep a stale `<skill>.hm-bak` copy that agents may list as a second skill. On each machine, as the user, just before switching (it removes only links into a Home Manager generation and the directories that are then empty; Codex's own `.system` stays):

```sh
cd ~ && for d in .agents/skills .claude/skills .codex/skills .config/opencode/skills .gemini/skills; do
  [ -d "$d" ] || continue
  find "$d" -mindepth 2 -lname '/nix/store/*-home-manager-files/*' -delete
  find "$d" -mindepth 1 -type d -empty -delete
done
```

### One-time cleanup before the first switch from agent-skills-nix

The previous skill manager (agent-skills-nix) linked each skill into its own read-only store tree from an activation script. Home Manager cannot link files through those links. On each machine, run this as the user just before switching (on dracaena, as `snowflake`):

```sh
find ~/.agents/skills ~/.codex/skills ~/.config/opencode/skills ~/.gemini/skills -maxdepth 1 \
  \( -lname '/nix/store/*-agent-skills-source-*' -o -name .agent-skills-managed.json \) -delete
```

`~/.claude/skills` holds one link per skill directory from the previous Home Manager generation (into `*-home-manager-files/.claude/skills/`). Home Manager now links each file inside a real directory, follows those old directory links into the read-only store, and activation fails with `mv: cannot move ... .hm-bak: Read-only file system`. Remove them and the stale manifest too:

```sh
find ~/.claude/skills -maxdepth 1 \
  \( -lname '/nix/store/*-home-manager-files/.claude/skills/*' -o -name .agent-skills-managed.json \) -delete
```

A directory that does not exist yet is reported and skipped.

## pstack

`modules/dev/ai/pstack.nix` adds pstack's skills as one skill source (see *Agent skills*), so every agent's skills directory gets them.

### Use it

After the user applies the configuration, start a fresh agent session and request:

```text
Use poteto-mode to <task>.
```

- Pstack's TDD skill is named `pstack-tdd`. The existing `tdd` stays available.
- The shared setup adds no hooks, automatic routing instructions, model sheets, or custom activation steps.
- The same module supplies Claude's agent-only plugin, described in [Claude companion](#claude-companion).

### Update the pinned release

`packages/pstack.nix` pins stable release `v0.9.96`, using `version = "0.9.96";` and `rev = "v${version}";` inside the derivation. The derivation rule updates the package version and source hash together.

1. Preview updates with `nix-update-git check packages/pstack.nix`.
2. Review upstream's release metadata to confirm that the proposed tag is stable.
3. Apply reviewed stable-release updates with `nix-update-git update packages/pstack.nix`.
4. Check `skills/poteto-mode/scripts/package.json`. If its production dependency changes, update the pinned Commander version and hash.
5. Rebuild to verify the fail-fast substitutions. They remove upstream's runtime installer and rename the TDD references.

### Runtime

- Bun is installed declaratively.
- The bundled `watch-pr`, `ship-pr`, and `orch` entrypoints run from their installed skill paths. They do not download dependencies or write into the Nix store.
- GitHub operations use the existing `gh` authentication.
- The upstream skills contain platform mappings. Model choices stay at their defaults.

Upstream dispatch instructions are unchanged:

- Codex uses the bundled `poteto-mode/references/codex-tools.md` mapping, and needs subagent support for parallel workflows.
- Claude workflows resolve their plugin-defined types through the agent-only plugin configured in the same module.
- OpenCode skill discovery was verified. Complete model-driven workflows were not.

### Claude companion

`modules/dev/ai/pstack.nix` also registers an agent-only personal plugin named `pstack` through Home Manager. It uses the same pinned upstream source as the shared skills, and keeps the original agent definitions:

- `pstack:poteto-agent`
- `pstack:comment-sicko`
- `pstack:thermo-nuclear-review-subagent`
- `pstack:thermo-nuclear-code-quality-review-subagent`

Home Manager owns both Claude's shared skill links and the companion plugin, using the skill manager's `link` layout. The other targets keep their existing synchronization.

After applying, inspect the native inventory without a model request:

```sh
claude plugin list --json
claude plugin details pstack
```

Expect these results:

- `pstack@skills-dir` is enabled.
- Its inventory contains four agents, zero skills, and zero hooks.

Continue to invoke the shared `poteto-mode` skill. It passes the installed skill path to its code delegates. No CLI marketplace install is required.

## git wip

```sh
git wip push         # push the current branch to private GitHub <you>/<name>-wip (created via gh if missing), remote `wip`
git wip push HOST    # push it to HOST:wip/<name>.git (bare repo created over ssh if missing), remote `wip-HOST`
git wip pull [HOST]  # pull the same branch back (rebases, per pull.rebase); never creates the repo
```

- `<name>` is the `origin` basename. Without `origin`, it is the repo folder name.
- Each wip repo stores `wip of <origin>`: in the GitHub description, or in the bare repo's `description` file. A mismatch aborts the push or pull, instead of using another project's repo.
- Pushes and pulls use your own ssh, with its approval prompt. Only repo lookup and creation use `gh`.
- A pull in a clone without the remote adds it, if the repo exists.
- `git wip <Tab>` completes `push`/`pull`, then the clone's wip hosts and ssh hosts (zsh and bash).

### Settings that keep the wip remote explicit-only

When `git wip` adds the remote, it sets only its URL (no fetch refspec) and these keys:

- No fetch refspec: pushes and pulls create no `wip-HOST/<branch>` refs, so the wip copy stays out of `git log --all`, `git branch -a` and `git switch`. `git pull` reads it through `FETCH_HEAD`.
- `remote.<name>.skipFetchAll=true`. Plain `git fetch`, `fetch --all`, and `remote update` then skip the remote.
- `remote.<name>.pruneTags=false`. The remote has no tags. With `fetch.pruneTags`, an explicit fetch would otherwise delete every local tag.
- `remote.origin.gh-resolved=base`, for the GitHub wip with a GitHub origin and no gh default yet. Otherwise `gh` on a TTY refuses to pick between the two remotes.

A wip remote added before this (with a fetch refspec and `wip-*/…` refs): `git remote remove wip-HOST` (drops its refs too), then the next `git wip push HOST` or `pull HOST` adds it again. `checkout.defaultRemote=origin`, which older runs set, is harmless; drop it with `git config --unset checkout.defaultRemote` if you like.
