# Host and flake output naming conventions

Researched 2026-10-21 against the pinned primary-source snapshots from the earlier popular-config survey. Star counts are that survey's observations, not a fresh popularity ranking. The initial research made no changes. Follow-up: the user later approved and completed the `cedrus`/`dracaena` output/profile migration; runtime hostnames and accounts were preserved.

## Recommendation

Use a machine identity for a NixOS output, such as `cedrus` or `dracaena`, and keep the login account separate. A NixOS configuration describes the whole machine, including any number of users. For standalone Home Manager, `user@machine` is a useful convention when one user has different configurations on several machines. An explicit selector may also be a descriptive profile name.

These are practical conventions, not mandatory syntax. The examples below are a small purposive sample and do not establish community-wide prevalence.

## Examples from the previously surveyed repositories

| Repository | Observed output and directory convention | Hostname/account distinction |
|---|---|---|
| fufexan/dotfiles, 1,152 stars | `nixosConfigurations.ganymede`, `hosts/ganymede` | `networking.hostName = "ganymede"`; embedded Home Manager user is `mihai`. [Outputs](https://github.com/fufexan/dotfiles/blob/ffc567f8f3530ccc877c52fb26fa4a577f1794f2/hosts/default.nix), [host](https://github.com/fufexan/dotfiles/blob/ffc567f8f3530ccc877c52fb26fa4a577f1794f2/hosts/ganymede/default.nix) |
| sioodmy/nixus, 928 stars | `calypso`, `pandora`, directories `hosts/<name>` | Helper explicitly sets `networking.hostName = name`; this equality is repository code, not an automatic property of flake outputs. [Host constructor](https://github.com/sioodmy/nixus/blob/5a91ee37cbc724cc1709b866c3cbacaa74d1bb95/hosts/default.nix) |
| Misterio77/Foundry, 1,345 stars | `atlas`, `alcyone`, etc.; `hosts/nixos/<name>` | `alcyone` explicitly declares hostname `alcyone`; user `gabriel` is imported separately. [Outputs](https://github.com/Misterio77/Foundry/blob/1daa7fb5bed4a6bfba233dd58a4b304f200638b7/flake.nix), [host](https://github.com/Misterio77/Foundry/blob/1daa7fb5bed4a6bfba233dd58a4b304f200638b7/hosts/nixos/alcyone/default.nix) |
| mitchellh/nixos-config, 3,117 stars | `vm-aarch64`, `vm-aarch64-utm`, `wsl`; `machines/<name>.nix` | Output `vm-aarch64` uses account `mitchellh`, while its shared VM module declares hostname `dev`. [Outputs](https://github.com/mitchellh/nixos-config/blob/40d483d74cf48d64379fc9a857237ee18c519ff4/flake.nix), [VM imports](https://github.com/mitchellh/nixos-config/blob/40d483d74cf48d64379fc9a857237ee18c519ff4/machines/vm-aarch64.nix), [hostname](https://github.com/mitchellh/nixos-config/blob/40d483d74cf48d64379fc9a857237ee18c519ff4/machines/vm-shared.nix) |
| ryan4yin/nix-config, 2,106 stars | `nixosConfigurations.ai-niri`, directory `hosts/idols-ai` | Runtime hostname is `ai`; `-niri` identifies a configuration variant, and `idols-` groups source directories. [Output](https://github.com/ryan4yin/nix-config/blob/cfafc94666a180e101e1a8c13475380de1c32505/outputs/x86_64-linux/src/idols-ai.nix), [host](https://github.com/ryan4yin/nix-config/blob/cfafc94666a180e101e1a8c13475380de1c32505/hosts/idols-ai/default.nix) |
| Mic92/dotfiles, 790 stars | Standalone Home Manager profile names include `common`, `desktop`, `macos`, `eve`, and `coder` | A wrapper maps hostnames to profiles; a profile can be reused across hosts. Its explicitly supported layout is `legacyPackages.<system>.homeConfigurations`. [Home Manager outputs/wrapper](https://github.com/Mic92/dotfiles/blob/0d242747c3a913e685df1ff75e482735aecb24a0/home-manager/flake-module.nix) |

## What a selector rename means

A flake attribute such as `nixosConfigurations.cedrus` selects a configuration value. It does not, by itself, set `networking.hostName`, create or rename a user account, change a home directory, or change Tailscale's advertised name. The examples where output and hostname differ above demonstrate the distinction. A repository's helpers can deliberately connect those names, so inspect those helpers and all references before renaming.

The NixOS installer accepts `--flake path#name` to choose the configuration by its output name. The generated name can be `nixos`; it does not require the machine's hostname. [Official NixOS installation manual](https://nixos.org/manual/nixos/unstable/#sec-installation-manual-installing)

Home Manager's CLI accepts an explicit `#name`; without one, its selection code checks username/hostname combinations and falls back to the username. This gives `username@hostname` a concrete ergonomic benefit for standalone Home Manager, but does not make it obligatory. [Official selection implementation](https://github.com/nix-community/home-manager/blob/master/home-manager/home-manager)

For this repository, a careful rename would update output keys, source paths if desired, helper defaults, checks and documentation references. Runtime hostnames, account names, tailnet destinations and secret identifiers should be separate decisions. A pure attribute-key rename can preserve the evaluated system; repository-generated helper commands or embedded source paths may still change the resulting closure. Compare evaluated hostnames/users and system derivation paths before and after rather than promise a byte-identical build.
