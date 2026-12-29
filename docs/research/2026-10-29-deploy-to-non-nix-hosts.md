# Deploying this flake to hosts without Nix

Research date: 2026-10-29. Question: can a NixOS configuration with Home Manager be deployed over SSH to a remote host that has no Nix, so that remote development needs no special editor tooling?

**Answer: only with root.** Root on a machine you can wipe gives full NixOS + Home Manager. Root on a machine you must keep gives Nix plus declarative system and user layers, not full NixOS. Without root, no tool can deploy a system configuration; only user-level Nix (nix-portable) is possible. The "any SSH host" case therefore still needs the user-level path for shared machines (clusters, lab or company servers).

## Decision table

| Target access | Tool | Result | Updates afterwards |
| --- | --- | --- | --- |
| Root (or passwordless sudo), machine can be wiped | nixos-anywhere | Full NixOS + HM from this flake, disks via disko | `nixos-rebuild switch --target-host` (as for `dracaena`) |
| Root, machine can be wiped, provider listed by nixos-infect | nixos-infect | NixOS in place of the existing distro | Same as above |
| Root, existing distro must stay | Nix installer + system-manager (+ HM standalone) | Nix-managed packages, `/etc` files and systemd services on Ubuntu/Debian; not full NixOS | `system-manager --target-host … switch --sudo` |
| No root | nix-portable | User-level Nix in a sandbox under `$HOME`; no services, no system config | `nix copy` + profile switch (unverified, see below) |

## nixos-anywhere

- 3.5k stars, active (pushed 2026-10-28). [Repository](https://github.com/nix-community/nixos-anywhere)
- Over SSH: if the target is not running a NixOS installer, it kexecs into one, partitions with disko, installs NixOS, and can copy extra files. This repository already used it to provision `dracaena`. [README](https://github.com/nix-community/nixos-anywhere/blob/main/README.md)
- Target requirements: log in as root or a user with passwordless sudo [quickstart](https://github.com/nix-community/nixos-anywhere/blob/main/docs/quickstart.md); x86-64 or aarch64 Linux with kexec support and at least 1.5 GB RAM excluding swap [requirements](https://github.com/nix-community/nixos-anywhere/blob/main/docs/requirements.md). The README still says x86-64 and 1 GB; the requirements page is the more specific source.
- **Destroys the target:** "Never use a production server as the target. It will be completely overwritten and all data lost."
- No Wi-Fi targets; a VPN needs a custom kexec installer.

## nixos-infect

- 1.9k stars, last pushed 2026-03-22. [Repository](https://github.com/elitak/nixos-infect)
- A root script run on the target that replaces the running distro with NixOS in place, then reboots. Tested on a list of VPS providers (DigitalOcean, Hetzner Cloud, Vultr, OVH, Oracle, GCP, AWS Lightsail, and others).
- "Wipes out the targeted host's root filesystem"; "high likelihood of rendering a system inoperable"; use only on new machines. Needs a root SSH key, because root has no password afterwards.
- Compared with nixos-anywhere: no declarative disk layout, and it is driven by provider-specific environment variables. Prefer nixos-anywhere when kexec works.

## system-manager (keep the existing distro)

- 1.8k stars, active (pushed 2026-10-26), by Numtide. [Repository](https://github.com/numtide/system-manager)
- Applies NixOS-style modules (packages, `/etc`, systemd services) atomically on a non-NixOS distro. Officially supported on NixOS, Ubuntu and Debian; other distros need extra settings.
- Remote deploys are supported: `system-manager --target-host user@host switch --flake .#cfg --sudo`. Prerequisites: **Nix installed on the target** (needs root once), the deploying user in `trusted-users`, and sudo for the switch. [Deploy remotely](https://github.com/numtide/system-manager/blob/main/docs/site/how-to/deploy-remotely.md)
- Covers system services, not the kernel, bootloader or the full NixOS module set. Combine it with standalone Home Manager for user config; that is deployed separately (for example `nix copy` + `activate`, or deploy-rs), because standalone Home Manager has no `--target-host`.

## No root: nix-portable

- 1.4k stars, active. [Repository](https://github.com/DavHau/nix-portable)
- Gives user-level Nix only: the store lives in `~/.nix-portable` and appears at `/nix/store` only inside a bwrap (user namespaces) or proot (slow fallback) sandbox. Programs from that store must run through nix-portable.
- Supports `nix profile` and atomic profile switches inside the sandbox. Home Manager activation (dotfile links, user services) does not work outside the sandbox. System configuration is impossible without privileges.
- **Unverified:** pushing with `nix copy --to ssh://host?remote-program=…` into nix-portable's store. The fallback is building or fetching on the target, which needs internet there.

## Implications for this repository

- Own servers (VPS, homelab): provision with nixos-anywhere and update with `nixos-rebuild --target-host`, as for `dracaena`. Adding the `nvim` Home Manager module to a host gives the same editor there; remote development is `ssh -t host nvim` or nvim's remote UI.
- Machines you cannot wipe but administer: Nix + system-manager + Home Manager standalone.
- Shared machines without root: sshfs.nvim for editing, plus optionally a `packages.<system>.nvim` output deployed through nix-portable.
