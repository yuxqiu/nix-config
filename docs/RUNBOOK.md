# Runbook

Operational commands for building, checking, and running this flake's hosts. To set up a new machine, follow [setup.md](setup.md).

## Build check

From the flake root:

```sh
nix build .#nixosConfigurations.cedrus.config.system.build.toplevel --no-link --print-out-paths
```

Do not activate configurations on the user's behalf.

### Host names

The profile directory, the NixOS output, the hostname and the tailnet name are the same. The login users:

| Host | Login user |
| --- | --- |
| `cedrus` | `yuxqiu` |
| `dracaena` | `bot` |
| `ficus` | none (root over SSH) |

### Apply a configuration manually

To apply manually, name the host's output:

```sh
os-switch cedrus
os-switch dracaena root@dracaena.taile30f2a.ts.net
os-switch ficus root@ficus.taile30f2a.ts.net
```

`os-switch` passes every argument after the host, the optional `user@host` target and its own flags (`--boot`, `--build-on`) to nh unchanged. For example: `os-switch cedrus --ask -- --show-trace`.

`--boot` makes the new generation the boot default without activating it (`nh os boot`); it takes effect at the next reboot. Use it for a change that must not happen on a live system, such as moving kept files between bind mounts and symlinks:

```sh
os-switch dracaena root@dracaena.taile30f2a.ts.net --boot
ssh root@dracaena.taile30f2a.ts.net systemctl reboot
```

`os-switch`, `os-install`, `os-flash`, `os-bootstrap` and `os-spec` tab-complete in zsh and bash: hosts from `profiles/hosts/` (run from the flake root), targets from your ssh hosts or (`os-flash`) removable disks, then their flags.

For a remote target, cedrus evaluates and the target builds by default (`nh os switch --build-host <target> --target-host <target>`). `--build-on` right after the target picks another strategy:

| Command | Evaluated | Built | What runs |
|---|---|---|---|
| `os-switch <host> <target>` | cedrus | target | nh `--build-host` + `--target-host` |
| `… --build-on remote` | target | target | `nix flake archive --to ssh-ng://<target>` uploads the flake and every input (fetched here first, private ones included), then the target runs `nix run path:<nixpkgs>#nh -- os switch path:<flake> -H <host>` |
| `… --build-on local` | cedrus | cedrus | nh `--target-host`; the closure is copied over |

```sh
os-switch dracaena root@dracaena.taile30f2a.ts.net --build-on remote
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
os-switch dracaena root@dracaena.taile30f2a.ts.net --dry
```

nh's `--dry` builds and shows the package diff, then stops before activation. To build on cedrus instead (under emulation): `nix build .#nixosConfigurations.dracaena.config.system.build.toplevel --no-link --print-out-paths`.

### Check every host on a small machine

For checking an update (for example `flake.lock`) where a full build of every host is not possible, such as dracaena (12 GB of memory, 32 GB of disk, aarch64). cedrus's system alone is 40 GiB, so it is not built there. What is checked instead: every host evaluates, every nixpkgs package comes from cache.nixos.org, and each package this repo builds itself still builds, one at a time.

Measured 2027-01-02, with nothing in the store:

| Host | Memory to evaluate | Fetched for a full build |
| --- | --- | --- |
| `cedrus` | 5.8 GB | about the system's 40 GiB |
| `dracaena` | 1.3 GB | 7.2 GiB, with the tools to build its own packages |
| `ficus` | 0.7 GB | 2.3 GiB |

1. Evaluate one host at a time, and list the packages it would build that the base revision does not. Nothing is built or fetched except flake inputs. From the flake root, in bash:

   ```sh
   work=$(mktemp -d)
   # Stands in for the private input, whose values no package depends on, so
   # this works without a key in the ssh-agent.
   mkdir "$work/nix-secrets"
   echo '{ acmeEmail = "a@example.com"; domain = "example.com"; }' > "$work/nix-secrets/dracaena.nix"

   # to_build FLAKE HOST: the derivations that no cache has
   to_build() {
     nix build "$1#nixosConfigurations.$2.config.system.build.toplevel" --dry-run \
       --override-input nix-secrets "path:$work/nix-secrets" --no-write-lock-file 2> "$work/log" ||
       { cat "$work/log" >&2; return 1; }
     sed -n '/will be built/,/will be fetched/s/^  //p' "$work/log" | sort
   }

   base="git+file://$PWD?rev=$(git rev-parse origin/main)"
   for host in $(ls profiles/hosts); do
     echo "== $host"
     to_build "$base" "$host" > "$work/old" && to_build . "$host" > "$work/new" || { echo "FAILED: $host"; break; }
     # Names with a version are packages; the rest is configuration.
     comm -13 "$work/old" "$work/new" | grep -E -- '-v?[0-9]+[.-][0-9]' |
       grep -vE -- '-(nixos-system|initrd-linux|linux-[0-9.]+-modules|perl-[0-9.]+-env)'
   done
   ```

   An error stops the loop with `FAILED`. Packages already in this machine's store are not listed: they have been built or fetched here before.

2. Sort the list. A line is either a package of this repo or of a flake input, which is expected, or a nixpkgs package that the cache lacks. For a nixpkgs package, ask the cache about its outputs, since a failed request during step 1 also puts a package on the list:

   ```sh
   for out in $(nix-store -q --outputs <drv>); do
     hash=$(basename "$out" | cut -c1-32)
     curl -s -o /dev/null -w "%{http_code} $out\n" "https://cache.nixos.org/$hash.narinfo"
   done
   ```

   `404` means Hydra failed or did not build it: pin it in `multiverse.lock` ("Pinned packages" below), then run step 1 again. Do not build it here. `prune-pins` removes the pin later. Unfree packages (Slack, Zoom, Claude Code) are never on cache.nixos.org and only repackage a download, so they are built like the repo's own.

3. Leave out the DMS suite (`dms-shell`, `dms-greeter`, `dms-plugin-*`, `dsearch`, `dux-qt-runtime`): every update rebuilds it and it usually builds. Evaluation still covers it; say in the commit that it was not built. Build the remaining packages one at a time, and free the space after each:

   ```sh
   nix build '<drv>^*' --no-link -L --max-jobs 1
   nix store gc
   ```

   `nix store gc` deletes everything that no generation or `result` link uses. A package of another architecture needs emulation on this machine (`binfmt.nix` of cedrus and dracaena). It is several times slower, and a failing test there can come from QEMU: try it on the real architecture before changing the package.

4. Say what was not checked: the finished system of a host that was not built, and VM tests. Without `/dev/kvm` those run slowly, and for another architecture not at all. The host's own build happens at the deploy, which changes nothing when it fails.

## Flake inputs

`flake.nix` is generated by flake-file from the `flake-file.*` options. AGENTS.md says where an input is declared; when several modules declare it, change them all (`grep -rn '<name>' --include='*.nix' flake modules profiles globals`).

After adding, changing or removing an input, run from the flake root (`git add` new files first):

```sh
nix run .#write-flake
```

It writes `flake.nix`, updates `flake.lock` for new and removed inputs, and adds `follows` for nested inputs this flake also has (`flake-edit follow`). If `flake.nix` changed, run it again: a `follows` added to an input that already has one gets its final layout only in the next run. `nix build .#checks.x86_64-linux.check-flake-file --no-link` fails until then.

- A file that reads a new input at its top level (e.g. `imports = [ inputs.<x>.flakeModules.default ]`) can't evaluate until `flake.nix` has it, so `write-flake` fails with "attribute '<x>' missing". Add the input to `flake.nix` by hand once, then run `write-flake`. Inputs read only inside `flake.modules.*` don't have this problem.
- "input '<a>/<b>' follows a non-existent input '<b>'": `<b>` was removed while `flake.nix` still has an added `follows` to it, which `write-flake` keeps. Delete that line from `flake.nix` and run `write-flake` again.
- "Removed N stale follows declaration" on every run, with `check-flake-file` failing: a `follows` written in a module names a nested input that no longer exists. Delete it from the module.
- To let an input keep its own copy of a nested input, set `inputs.<nested>.autoFollow = false;` on it in the module.
- `os-update` moves inputs pinned to a tag (`?ref=<tag>`) in the modules, then runs `write-flake`. To hold one back, end its line with `# pin`.
- "cannot hash the dependencies of ...": nix-update-git can't compute `npmDepsHash` next to a `postPatch` or `patches`, nor `cargoHash` next to `cargoPatches`. It skips that package and updates the rest; `os-update` finishes, then exits 1. For an npm package, set `npmDeps` instead, as in `packages/folio.nix`, so its version still updates.
- A hash mismatch in `folio-*-npm-deps`, `codeburn-*-npm-deps`, `paseo-plugin-better-paseo-*-npm-deps` or `acpx-*-pnpm-deps` after `os-update`: the version moved and the dependency hash is set by hand. Put the hash nix prints into `npmDeps.hash` (codeburn also has `dashDeps.hash` and `recapDeps.hash`; acpx has `pnpmDeps.hash`). The version in these names is what makes an old hash fail: without it Nix silently reuses the previous version's dependencies.

## Pinned packages

`multiverse.lock` (nixpkgs-multiverse's lock format) lists nixpkgs packages taken from an older nixpkgs revision because cache.nixos.org lacks nixpkgs' build of them (it failed, or Hydra did not build it); why each is pinned is in DECISIONS. A pin's name is the package's attribute path (`opencode`, `pkgsStatic.qemu-user`). `os-update` runs `prune-pins` after `nix flake update`: it removes every pin whose nixpkgs build, at the new lock, is on cache.nixos.org for each host system it is available on, and prints why it keeps the others. It exits non-zero without changing anything when cache.nixos.org cannot be reached.

Run the commands below from the flake root. They read the index through the `multiverse` input's Nix library; its CLI, `mvs`, is not needed (no cache has it, so it would be compiled).

To pin a package `<attr>` that cache.nixos.org lacks (find them with `nix build <host toplevel> --dry-run`: a nixpkgs package under "will be built" whose derivation equals `nix eval --raw nixpkgs/<locked rev>#<attr>.drvPath`):

1. Confirm the failure and find the last good build: `nix shell nixpkgs#hydra-check -c hydra-check --channel unstable --arch x86_64-linux <attr>` (and `--arch aarch64-linux`). Note the failing build's link for DECISIONS. A failure caused by a dependency shows as "Dependency failed"; its build page names the dependency.
2. List every version that Hydra built, each with the store path of its newest build (`path`) and the pin for the nixpkgs revision that build is from (`pin`). It takes seconds and fetches only multiverse's index:

   ```sh
   nix eval --json --impure --expr '
   let
     attr = "<attr>"; system = "x86_64-linux";
     multiverse = (builtins.getFlake (toString ./.)).inputs.multiverse;
     mv = multiverse.lib.mkMultiverse { inherit system; };
     data = builtins.fromJSON (builtins.readFile "${multiverse}/data-pins.json");
     read = name: builtins.fromJSON (builtins.readFile (builtins.fetchTree {
       type = "file"; url = "${data.baseUrl}/${data.files.${name}.tag}/${name}"; inherit (data.files.${name}) narHash;
     }).outPath);
     closed = read "outpaths-${system}.json"; current = read "tip-outpaths-${system}.json";
     # version -> [ digest name offset ]; name is left out when it is attr-version.
     builds = (closed.attrs.${attr} or { }) // (current.attrs.${attr} or { });
     field = i: default: build: if builtins.length build > i then builtins.elemAt build i else default;
     offsets = builtins.listToAttrs (builtins.genList (i: { name = builtins.elemAt mv.revs i; value = i; }) (builtins.length mv.revs));
     pin = version: build: let
       # Without an offset the build is from the newest revision with that
       # version, among those the data covers.
       newest = offsets.${(mv.lifetimeOf attr version).latestLabel};
       covered = current.revisionCount - 1;
       offset = field 2 (if newest < covered then newest else covered) build;
     in {
       path = "/nix/store/${builtins.head build}-${field 1 "${attr}-${version}" build}";
       pin = { inherit (builtins.elemAt mv.revisions offset) rev date; label = builtins.elemAt mv.revs offset; inherit version; };
     };
   in builtins.mapAttrs pin builds'
   ```

   Take the newest version. One that is not listed has no build there.
3. Add its `pin` by hand as `"<attr>": { … }` under `pins` in `multiverse.lock`, sorted by name, then check that `nix eval --raw .#nixosConfigurations.<host>.pkgs.<attr>.outPath` prints its `path` (on an x86_64 host).

   The index has no entries for attributes inside a package set (`pkgsStatic.qemu-user`), so step 2 doesn't apply to them. For those, take the newest revision of `mv.revisions` (`mv` as in step 2; its `label` is the date and the first 12 characters of `rev`) whose output of the attribute is on the cache (`curl -s -o /dev/null -w '%{http_code}' https://cache.nixos.org/<hash>.narinfo` answers 200). `readLock` accepts only revisions in the index.
4. Record the pin, the failing Hydra build and the revision chosen in DECISIONS.
5. Build-check: every use of `pkgs.<attr>` now gets the pinned build. A package from a flake input sees the overlay only when the input builds it from the `pkgs` it is given (its module's `package` default or its overlay); one built from the input's own nixpkgs import (`inputs.<x>.packages.<system>`) does not. Check with `nix-store -q --references` on its derivation that the pinned version is the one used. When nixpkgs builds it again, `os-update` removes the pin.

## Formatting and lint checks

The flake snapshots Git-tracked files. Add new source and policy files with `git add` before you run these checks. None of the commands in this section activates a configuration.

### Run the fast lint checks

Run the fast checks separately from the full host builds:

```sh
nix build .#checks.x86_64-linux.formatting \
  .#checks.x86_64-linux.deadnix \
  .#checks.x86_64-linux.statix \
  .#checks.x86_64-linux.check-flake-file --no-link
```

- `check-flake-file` fails when `write-flake` would change `flake.nix` ("Flake inputs" above).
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

- ARM Linux includes the `nixos-dracaena` and `nixos-ficus` host checks.

From another platform, select a check explicitly and supply a compatible remote builder. For example:

```sh
nix build .#checks.aarch64-linux.nixos-dracaena --no-link -L \
  --builders 'ssh://root@dracaena.taile30f2a.ts.net aarch64-linux'
```

- The remote-builder command requires SSH access for the Nix daemon. An interactive user SSH login alone does not give that access.
- `nix flake check --all-systems -L` attempts all check builds. It therefore needs builders for every required platform.
- `--all-systems` does not provide emulation.

### Expected warning: `unknown flake output 'modules'`

This warning is expected, and it is not a failed check. `flake-parts` provides this generic output for the repository's module exports, but Nix's built-in checker does not recognize its schema. Keep the output.

## Secrets (sops, post-quantum age keys)

Every recipient is a post-quantum age key (`age1pq1…`, hybrid ML-KEM-768 + X25519). sops wraps the data key separately for each recipient. One classic key in a rule therefore silently drops the post-quantum protection. `sops-update-key` refuses classic keys.

### Where the keys live

- **Hosts:** each host has its own key at `/var/lib/sops-nix/key.txt` (a kept directory with an ephemeral root, so it is at the same path under the persistent filesystem), with the public key next to it as `key.txt.pub`. [setup.md](setup.md) makes it before the first boot: `os-install` makes it on a tmpfs on the installing machine and copies it onto the new system; `os-bootstrap` makes it on the machine itself. Both grant it access to the host's secrets. If the key is still missing at activation, `modules/base/nixos/sops.nix` generates one (on a host with an ephemeral root only while `/var/lib/sops-nix` is mounted), which then needs `sops-update-key add` before the host can decrypt.
- **Admin key:** a Proton Pass custom item in vault `sops` with title `age-admin`. Its hidden field `key` holds the `AGE-SECRET-KEY-PQ-1…` line.
  - When you give `admin`, the helpers fetch the key once at the start with `pass-fetch` (`packages/pass-fetch.nix`), which asks for the sudo password. Approve the login link it prints, after checking that it starts with `https://account.proton.me/`.
  - Proton Pass is logged out before sops or the editor starts.
  - The key is never written to disk; it is in memory until the command ends.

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

Two checks cover the secrets tooling, with a fake `pass-fetch`. `.#checks.x86_64-linux.pass-ssh` tests the real one with a fake Proton Pass.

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

In `proxy`, only Xray reaches the internet over the physical links (`only-xray-egress.service`, an nftables table of the same name). The rules stay when Xray stops or crashes, and Xray restarts 5 s after a crash. Consequences:

- With Xray down there is no internet, only the LAN. `systemctl status xray` says why; `os-spec base` gets out.
- Captive portals, and any DNS server on the LAN, are unreachable. Log in to the network from `base` first.
- LAN devices with public addresses (some campus networks, IPv6) are reached through the proxy or not at all.
- `direct` (freedom) rules in the sops config still leave unproxied: they are Xray's own traffic.

```sh
sudo nft list table inet only_xray_egress
```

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

The Rex server runs as the user service `rex` on cedrus and dracaena and listens on the host's tailnet address, port 7297. On cedrus it runs only while the user is logged in (no lingering); on dracaena `bot` lingers, so it runs from boot. The phone (signed in to Tailscale as the node owner) connects to:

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

## Paseo

The Paseo daemon runs on dracaena as the system service `paseo`, as `bot`, from boot. It serves the web page to the tailnet only:

```text
https://dracaena.<tailnet>.ts.net:6767
```

cedrus has only the desktop app. Add dracaena in it once: "Direct connection", host `dracaena.<tailnet>.ts.net`, port 6767, "Use SSL" on. OpenSnitch asks the first time the app connects.

Check the daemon and the page's address (as root), and the schedules (as `bot`):

```sh
systemctl status paseo tailscale-serve
journalctl -u paseo
tailscale serve status
paseo schedule ls
```

The daemon's settings are `services.paseo.settings` in the flake, and the desktop app's are in `modules/dev/paseo.nix`. What is changed in the apps is undone at the next start of the daemon, or the next switch or boot of cedrus. Schedules, projects and agent sessions are kept in `~/.paseo` and are not affected.

Plugins are part of `services.paseo.settings`, so add them there, not in the app: read its code (it runs with all of `bot`'s access), package it as `packages/paseo/paseo-plugin-<id>.nix`, with `<id>` from its `paseo-plugin.json`, and add the id to `plugins` at the top of the daemon's module in `modules/dev/paseo.nix`. Paseo does not run a manifest's `build` steps for these, so the package must (as better-paseo's does). `os-update` updates the plugins. Their own settings, changed in the app, are in `~/.paseo/plugin-settings` and stay. After a start the daemon refuses connections (503) until the plugins are compiled, about 10 seconds on dracaena.

A switch that changes the service restarts the daemon, which ends running agents. Paseo's version comes from nixpkgs. `os-update` moves the `paseo` input, which gives only the NixOS module; the two versions need not match.

cedrus ran a daemon of its own before. If its data is still there, delete it:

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

## SSH host aliases

The SSH module uses the `tailnet` keys directly as aliases, one per host in `globals/tailnet.nix`. Each entry sets only the destination hostname. The aliases set no `User`, so supply the login user on the command line:

```sh
ssh bot@dracaena
ssh root@dracaena
```

To inspect resolution without connecting:

```sh
ssh -G root@dracaena
```

## SSH keys from Proton Pass

`pass-ssh KEY...` loads the named SSH keys of the Proton Pass vault `ssh` into the host's agent. `KEY` is the item's title, exactly as in Proton Pass. Run it again after a reboot or when the agent restarts.

```sh
pass-ssh github-login github-sign          # on cedrus, into sshure; asks for the sudo password
ssh -t root@dracaena pass-ssh github-bot-login github-bot-sign   # from cedrus, into bot's ssh-agent
```

1. Open the link it prints and approve the login in the browser. Check that the link starts with `https://account.proton.me/`.
2. It logs out of Proton Pass, then adds the keys and prints one `Identity added` line per key.

- On dracaena, always run it as root over ssh, never from a `bot` shell (THREAT_MODEL, "SSH keys for agents").
- Load only keys made for the agents into dracaena: it signs without asking.
- A name that is unknown, or that two items share, adds nothing and lists the titles in the vault.
- `LOGOUT FAILED`: no key was added, and the login is still valid at Proton. Revoke it at account.proton.me, under *Security and privacy*, *Session management*.
- A key with a passphrase asks for it in the terminal. `pass-ssh` does not read it from the item's hidden field.
- An account with an extra password for Proton Pass does not work: pass-cli asks for it on a terminal, which the login has none of.
- Loaded keys: `ssh-add -l` on cedrus, `ssh bot@dracaena ssh-add -l` for dracaena. Remove them all with `ssh-add -D`.
- Tab completes the key names in `globals/identity.nix`, since asking Proton Pass would need a login.

`nix build .#checks.x86_64-linux.pass-ssh` tests it with a fake Proton Pass: which keys are loaded, the logout on every way out, and whether the user's other processes can read the login.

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
nix flake update dms dank-greeter dms-plugin-registry danksearch
```

The upstream Home Manager module writes settings and plugins under `~/.config/dms/`. Service restart triggers use the generated settings and plugin settings files there.

### Check after applying

After applying the configuration, check the bar calendar, plugins, search, and greeter in the live desktop session. Build checks need no activation.

### Calendar

- The built-in bar calendar does not require Dank Calendar for month navigation.
- Dank Calendar (`dcal`) is not installed.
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
- acpx: `acpx claude exec "prompt"` for one run; `acpx codex sessions new`, then `acpx codex "prompt"` for a session. It uses each agent's existing login. Set up here: `claude`, `codex`, `antigravity`, `opencode`.

## Commit generation

`opencodecommit` reports `opencodecommit: using provider/model` before every attempt. If Git rejects a generated commit, `opencodecommit` prints the original generated message after Git's diagnostics, for manual reuse.

To select a specific model:

```sh
OPENCODECOMMIT_MODEL=provider/model opencodecommit
```

## Hunk comment export

Hunk comes from `modules/dev/review.nix`, with tuicr and tongs.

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
- Agent session on this flake with the host store: `vm-run forge -p ~/.dotfiles`; a `nix build` there reuses what the host has built. Paths the host garbage-collects during a run disappear from the guest. A build in the guest that stops at "opening lock file …: Permission denied" hit a lock the host made after the VM started (earlier ones are hidden at boot): start a new VM.
- SSH agent in one session: `vm-run agent -A -p ~/proj` or `vm-run attach -A <id>` (e.g. to `git push` from the guest). sshure asks in that terminal before each signature; answer no to any prompt you did not cause. Without `-A` no session gets the agent. Fails at once if `SSH_AUTH_SOCK` is not a socket.
- Size per run: `--cpus N --mem 12G` (not exactly 2G on x86_64: microvm.nix issue #171).
- Backend: each host names one in its `profiles/hosts/<host>/vm-run.nix` (`programs.vm-run.backend = "qemu"`, the files in `modules/virtualization/vm-run/_backends/`), plus its guest settings in `programs.vm-run.guest` (cedrus: `microvm.cpu = "Skylake-Client-v4"`). The QEMU backend needs `/dev/kvm`; without it a run fails at start.
- Changing networks: the destination filter is made from the host's routes when a VM starts. Stop VMs before changing Wi-Fi, VPNs or routes and start them again; a LAN joined while a VM runs is blocked only where a fixed non-public range covers it.
- Agent logins: `agent` and `forge` share the storage `agent` (`~/.local/share/vm-run/storage/agent`), separate from the host's logins. Log in once inside a VM (`claude`, `codex login --device-auth`, `opencode auth login`, …); later runs keep it. Reset: delete that directory while no agent/forge VM runs.
- Map or unmap a directory in a running VM: `vm-run mount [--ro] <id> DIR [NAME]`, `vm-run umount <id> NAME` (refused while a guest process uses it).

### One-time copy of Claude Code's `.claude.json` into `~/.claude`

Generations before 2027-01-01 kept `~/.claude.json` as a file of its own; Claude Code now reads `~/.claude/.claude.json` (`CLAUDE_CONFIG_DIR`, set in the `claude` command). Without the copy it starts as on a first run: no trusted folders, no MCP servers added by hand. Close every Claude Code and stop the agent/forge VMs, then, just before switching:

```sh
# the host's own, on each host
cp -p ~/.claude.json ~/.claude/.claude.json
# the one the agent and forge VMs share, on a host that runs them: in a VM,
# since guests can write that storage and could have left a link in it
vm-run agent -- cp -p /home/user/.claude.json /home/user/.claude/.claude.json
```

After a reboot, once Claude Code shows the old settings, delete the originals: `/persist$HOME/.claude.json` and `~/.local/share/vm-run/storage/agent/home/user/.claude.json`.

If Claude Code reports "Configuration error" before the switch, exit and start it again; "Reset to default configuration" discards the settings.

## Agent skills

`modules/dev/ai/skills/skills.nix` installs every skill into each agent's skills directory:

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

The previous skill manager (agent-skills-nix) linked each skill into its own read-only store tree from an activation script. Home Manager cannot link files through those links. On each machine, run this as the user just before switching (on dracaena, as the agents' account):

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

`packages/pstack.nix` pins a stable release, using `version` and `rev = "v${version}";` inside the derivation. The derivation rule updates the package version and source hash together.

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

Home Manager owns both Claude's shared skill links and the companion plugin.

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
git wip push             # push the current branch to private GitHub <you>/<name>-wip (created via gh if missing)
git wip push HOST:DIR    # push it to HOST:DIR/<name>.git (bare repo created over ssh if missing)
git wip pull [HOST:DIR]  # pull the same branch back (rebases, per pull.rebase); never creates the repo
```

- `<name>` is the `origin` basename. Without `origin`, it is the repo folder name.
- DIR is as in `scp`: relative to the home directory on HOST unless it starts with `/`. On dracaena use `dev` (`git wip push dracaena:dev`): the rest of the home is wiped at every boot.
- Each wip repo stores `wip of <origin>`: in the GitHub description, or in the bare repo's `description` file. A mismatch aborts the push or pull, instead of using another project's repo.
- Pushes and pulls use your own ssh, with one connection each (one approval prompt). Only the GitHub repo's lookup and creation use `gh`.
- The clone keeps no remote and no refs for the wip repo, and no tags go either way.
- `git wip <Tab>` completes `push`/`pull`, then ssh hosts (zsh and bash).

Remotes `wip` and `wip-HOST` in clones used with an older `git wip` are no longer read: `git remote remove <name>`.
