# Useful ideas from popular personal Nix configurations

Researched 2026-10-21; GitHub repository metadata was retrieved at **2026-10-21 23:18 UTC**. Counts are point-in-time observations, not a claim about later popularity. All eight shortlisted repositories meet the requested **at least 100 GitHub stars**; the code citations below pin the inspected commits. This is a source audit and proposal, not an implementation or runtime test.

## Recommendation

Keep this repository's existing flake-parts/import-tree architecture, niri/DMS desktop, restic backups, and sops integration. The best things to borrow are small operational improvements. Start with bounded generation cleanup and visible, verified backups; then make existing verification reproducible. Named workspaces and generated SSH aliases are optional daily-use choices.

| Priority | Idea | Why it fits this repository | Effort |
|---|---|---|---|
| 1 | Keep recent bootable generations when cleaning | Existing `gc-nixos` deletes every old system generation | Small |
| 2 | Verify backups, report failures, and document a restore | Existing daily restic backup lacks declared checks and failure/staleness reporting | Small–medium |
| 3 | Add formatting/lint checks to the flake, then run them in CI | Formatter and linters are installed; checks currently cover host builds | Small locally; credentials complicate CI |
| 4 | Use named niri workspace roles | Current number bindings address dynamic workspace indices | Small, optional behavior change |
| 5 | Generate SSH aliases from the existing host registry | Tailnet names exist centrally, but SSH configuration has only generic settings | Small, optional |
| 6 | Exercise network policy in a minimal NixOS VM test | A successful build does not establish allowed/denied IPv4 and IPv6 connectivity | Medium |
| 7 | Review host derivation/package changes on flake updates | Lock updates can affect services and large package sets beyond the lock diff | Small locally; medium in CI |

## Evaluated repositories

| Repository | Stars | Detected license | Inspected commit | Fit / outcome |
|---|---:|---|---|---|
| [mitchellh/nixos-config](https://github.com/mitchellh/nixos-config) | 3,117 | MIT | `40d483d74cf4` | Personal NixOS work environment; selected examples did not offer a stronger gap than the recommendations below. |
| [ryan4yin/nix-config](https://github.com/ryan4yin/nix-config) | 2,106 | MIT | `cfafc94666a1` | Best fit for niri workspace roles, restic observability, and actual firewall tests. |
| [Misterio77/Foundry](https://github.com/Misterio77/Foundry) | 1,345 | MIT | `1daa7fb5bed4` | Formerly Misterio77/nix-config; good recovery/backup reference, but its snapshot-backed Borg design is a larger change here. |
| [fufexan/dotfiles](https://github.com/fufexan/dotfiles) | 1,152 | MIT | `ffc567f8f353` | Best small maintenance example: bounded nh cleanup. Hyprland-specific monitor automation is not directly portable. |
| [sioodmy/nixus](https://github.com/sioodmy/nixus) | 928 | GPL-3.0 | `5a91ee37cbc7` | Formerly sioodmy/dotfiles; inspected CI and menu scripts. Existing DMS already covers most menu workflows. |
| [Mic92/dotfiles](https://github.com/Mic92/dotfiles) | 790 | MIT | `0d242747c3a9` | Strong package/test discovery and interactive NixOS test driver. Much of the fleet machinery is excessive for two hosts. |
| [EmergentMind/nix-config](https://github.com/EmergentMind/nix-config) | 657 | MIT | `3798e3c9144c` | Useful host-derived SSH entries. Do not copy its hostSpec/secrets architecture wholesale. |
| [isabelroses/dotfiles](https://github.com/isabelroses/dotfiles) | 454 | EUPL-1.2 | `98295825a84c` | Useful formatting check, per-host update diffs, and a concrete restore guide; different copyleft license. |

Metadata sources: [GitHub API](https://api.github.com/repos/Misterio77/Foundry), [GitHub API](https://api.github.com/repos/mitchellh/nixos-config), [GitHub API](https://api.github.com/repos/EmergentMind/nix-config), [GitHub API](https://api.github.com/repos/fufexan/dotfiles), [GitHub API](https://api.github.com/repos/sioodmy/nixus), [GitHub API](https://api.github.com/repos/isabelroses/dotfiles), [GitHub API](https://api.github.com/repos/Mic92/dotfiles), [GitHub API](https://api.github.com/repos/ryan4yin/nix-config). Licenses are GitHub's detected SPDX identifiers for the inspected repositories; review individual file headers before copying code. The proposed adaptation ideas do not require vendoring their files. `Lyndeno/nix-config` was also checked but has only 17 stars, so it does not qualify for this survey; the user's Nautilus styling already refers to that configuration.

## 1. Bounded generation cleanup

[fufexan’s nh module](https://github.com/fufexan/dotfiles/blob/ffc567f8f3530ccc877c52fb26fa4a577f1794f2/system/nix/nh.nix) enables `programs.nh.clean` and passes `--keep-since 30d`. Borrow the retention policy and use the appropriate NixOS cleanup module for system generations.

Here, [zsh.nix](../../modules/cli/shells/zsh.nix) defines `gc-nixos` with `nix-env --delete-generations old` on the system profile, followed by `nix-collect-garbage -d`; [nh.nix](../../modules/nix/nh.nix) only enables the program. Keeping a recent time window would preserve more rollback choices after a bad update. This is a change to the existing cleanup behavior, not a reason to install a second Nix helper.

Tradeoff: retained closures consume disk space. Choose a time/count policy deliberately; the sample's 30 days is an example, not a requirement. Do not enable competing cleanup timers. Validation should list retained profile generations before/after a dry-run-capable cleanup and check that the current and chosen fallback generations remain rooted; no cleanup was run during this research.

## 2. Verified backups with failure and staleness visibility

[ryan4yin’s restic module](https://github.com/ryan4yin/nix-config/blob/cfafc94666a180e101e1a8c13475380de1c32505/modules/nixos/base/restic-backup.nix) sets `checkOpts = [ "--read-data-subset=1/20" ]`, writes a last-success timestamp after the complete backup/prune/check succeeds, and attaches an `onFailure` notifier. Its [alert rules](https://github.com/ryan4yin/nix-config/blob/cfafc94666a180e101e1a8c13475380de1c32505/hosts/12kingdoms-youko/homelab-services/monitoring/alert_rules/restic-backup.yml) detect a last success older than two days and an absent success metric.

Your [backup.nix](../../profiles/hosts/cedrus/backup.nix) already has daily persistent restic/rclone backup of `Documents`, retention pruning, and a manual iPhone backup. It does not declare `checkOpts`, an `onFailure` unit, or a last-success freshness check. Keep its repositories and sops credentials. Add a bounded integrity check and a small status/notification path visible through DMS; a local timestamp checker can provide freshness without adopting the example's Prometheus/Alertmanager stack. Root system backup failures need a reliable bridge to the desktop user session; a root `notify-send` by itself is not sufficient.

Also borrow the explicit recovery procedure from [Isabel’s restore guide](https://github.com/isabelroses/dotfiles/blob/98295825a84ca46adb492320ff8f979ecca5065b/docs/src/content/docs/guides/restoring-backups.md): describe how to find snapshots, obtain credentials when the original host is unavailable, and restore into a temporary directory. Adapt commands to restic/rclone, rather than copy its Borg/PostgreSQL commands. Your current [runbook](../RUNBOOK.md) has no backup recovery section. A restore drill of a known harmless file would verify recoverability; an integrity check alone cannot prove that the intended files and credentials are recoverable.

Tradeoffs: pack reads consume network/Koofr traffic and may extend backup time, so choose a schedule/subset based on repository size. A repeated `1/20` sample is a partial check, not evidence that every stored byte was verified. Recovery keys must be available outside the machine and outside the repository they unlock. No live backup was accessed for this audit.

## 3. Reproducible formatting/lint checks before CI

[Isabel’s formatting derivation](https://github.com/isabelroses/dotfiles/blob/98295825a84ca46adb492320ff8f979ecca5065b/modules/flake/checks/formatting.nix) runs `treefmt --ci` against the flake source and exposes it via [flake checks](https://github.com/isabelroses/dotfiles/blob/98295825a84ca46adb492320ff8f979ecca5065b/modules/flake/checks/default.nix). [EmergentMind’s check module](https://github.com/EmergentMind/nix-config/blob/3798e3c9144ceead9475c82915305a32c4399846/checks/default.nix) integrates `pre-commit-hooks` as a flake derivation, including damaged-symlink detection. These are concrete checks, rather than merely having formatting tools available.

Here, [ergonomics.nix](../../profiles/configs/ergonomics.nix) already exports checks for Home Manager and NixOS host outputs and a `nixfmt-tree` formatter; [Nix language tooling](../../modules/dev/languages/nix.nix) already installs `deadnix` and `statix`. Add checks that run those existing tools with a reviewed baseline. Then run the checks on trusted changes; there is currently no `.github/` workflow directory. Do not describe host-build checks or niri validation as missing.

For cheap semantic assertions, [ryan4yin’s evaluation expression](https://github.com/ryan4yin/nix-config/blob/cfafc94666a180e101e1a8c13475380de1c32505/outputs/x86_64-linux/tests/security-exporters/expr.nix) extracts actual evaluated policy values, and its [workflow](https://github.com/ryan4yin/nix-config/blob/cfafc94666a180e101e1a8c13475380de1c32505/.github/workflows/flake_evaltests.yml) explicitly compares the JSON suite result to `true`. This avoids a test job that merely prints a failure value while returning success. Use a few high-value invariants—such as firewall access restrictions or service settings—rather than duplicate every configuration line.

Tradeoffs: your [flake](../../flake.nix) has a private `git+ssh` `nix-secrets` input. A hosted runner cannot evaluate the whole flake unauthenticated, and fork pull requests must not receive its credentials. Start with local checks or a trusted/self-hosted job, or separate public checks from private-host evaluation. Do not copy a public CI YAML and expect it to work. Avoid unrelated repo-wide automatic rewrites when introducing the checks.

## 4. Optional: stable named workspaces and app routing

[ryan4yin’s laptop output configuration](https://github.com/ryan4yin/nix-config/blob/cfafc94666a180e101e1a8c13475380de1c32505/hosts/12kingdoms-shoukei/niri-hardware.kdl) declares named workspaces such as `1terminal`, `2browser`, and `3chat`. Its [keybindings](https://github.com/ryan4yin/nix-config/blob/cfafc94666a180e101e1a8c13475380de1c32505/home/linux/gui/niri/conf/keybindings.kdl) target these names, and [window rules](https://github.com/ryan4yin/nix-config/blob/cfafc94666a180e101e1a8c13475380de1c32505/home/linux/gui/niri/conf/windowrules.kdl) route new Ghostty/browser/chat windows to their roles. A [startup script](https://github.com/ryan4yin/nix-config/blob/cfafc94666a180e101e1a8c13475380de1c32505/home/linux/gui/niri/reorder-workspaces.sh) restores the intended per-output order.

Your [bindings](../../modules/desktop/niri/configs/binds.nix) use numeric dynamic indices, and the inspected niri modules declare no named workspaces or `open-on-workspace` app routing. If you want predictable destinations, start with only two or three names and corresponding name-based shortcuts. This could make `Mod+2` always mean the browser workspace instead of whichever workspace currently occupies index two.

Tradeoffs: this changes the feel of a dynamic workspace workflow; automatic routing can be annoying when opening a browser for the current task. Skip it if spatial/dynamic organization is intentional. Borrow the roles, not the sample's monitor names, app list, hardcoded home path, or host-specific reorder script. Test unplug/replug and multiple outputs before adding startup reordering.

## 5. Optional: SSH aliases derived from the host registry

[EmergentMind’s SSH generation module](https://github.com/EmergentMind/nix-config/blob/3798e3c9144ceead9475c82915305a32c4399846/modules/home/ssh-auto-entries.nix) derives host aliases, hostnames, users, and optional remote-unlock entries from its flake inventory. It also demonstrates SSH multiplexing with `ControlMaster`, a control socket path, and `ControlPersist`.

Your [registry](../../profiles/hosts/registry.nix) already has `my.tailnetHosts`, including the nontrivial mapping from `snowflake-dracaena` to `snowflake.taile30f2a.ts.net`, while [SSH configuration](../../modules/cli/ssh/ssh.nix) contains generic defaults and `config.d/*` includes without generated entries. A small map from this existing registry could make `ssh snowflake-dracaena` resolve to the intended host and user. There is no need for the sample's custom `hostSpec`, YubiKey model, secret module, or remote-unlock machinery. Optionally scope connection multiplexing to the two trusted hosts if repeated administrative commands are noticeably slow.

Tradeoffs: aliases and included manual config need a clear precedence; multiplexed connections persist across individual command invocations and may outlive a network change. Preserve the user's current `ForwardAgent = false`, known-host checking, and key-loading policy. The sample's permissive remote-unlock host-key settings are unrelated to ordinary tailnet access and should not be copied.

## 6. Minimal runtime firewall test

[ryan4yin’s dual-stack firewall test](https://github.com/ryan4yin/nix-config/blob/cfafc94666a180e101e1a8c13475380de1c32505/tests/security-exporters.nix) uses `pkgs.testers.runNixOSTest`, three virtual machines, test TCP listeners, and both successful and rejected `nc` connections. It verifies IPv4 and IPv6 separately, including loopback and trusted/untrusted clients. Its [workflow](https://github.com/ryan4yin/nix-config/blob/cfafc94666a180e101e1a8c13475380de1c32505/.github/workflows/flake_evaltests.yml) builds the actual VM test after evaluation checks.

This is a useful technique for your [firewall module](../../modules/networking/firewall.nix), tailnet-bound services, and [cloud host configuration](../../profiles/hosts/dracaena/default.nix). Existing toplevel build checks prove the configuration builds; they do not prove connection behavior. Start with one policy you care about—an administration/agent port reachable only through its intended interface—and import the real module into a minimal test node. Cover both an allowed path and a denied one, so a completely blocked service does not produce a false pass.

Tradeoffs: VMs require Linux virtualization resources and take longer than evaluation checks. This is worthwhile for network boundaries, not a mandate to turn every desktop setting into an integration test. For interactive diagnosis, [Mic92’s test helper](https://github.com/Mic92/dotfiles/blob/0d242747c3a913e685df1ff75e482735aecb24a0/home/bin/nixos-test) builds `.driver` and opens VNC for test VMs; do not vendor that larger helper unless you need it.

## 7. Update review that shows resulting host changes

[Isabel’s diff workflow](https://github.com/isabelroses/dotfiles/blob/98295825a84ca46adb492320ff8f979ecca5065b/.github/workflows/diff.yml) discovers NixOS/Darwin hosts and runs a derivation-diff action for each toplevel on pull requests. The useful idea here is to review the resulting host/package change alongside `flake.lock` changes. Existing build checks establish buildability but do not summarize what an input update changes.

Follow-up inspection found that the existing `os-switch` already invokes `nh`, whose build/switch commands support package diffs. Reuse that behavior. The useful addition is an explicit build-and-review command for a chosen host before activation, with an optional saved per-host report; automatic pull-request output can follow once the private-input access model is resolved. A deployed-versus-proposed comparison also includes pending configuration changes, so label its baseline clearly. A diff strictly attributable to one lock update requires capturing both revisions. Keep the result read-only and let the user apply the configuration, matching this repo's workflow. The example also collects evaluation statistics, but that extra measurement machinery is unnecessary unless evaluation time becomes a specific problem.

Tradeoffs: full closure comparison may require realizing both revisions; derivation-level comparison can be cheaper but answers a different question. Access to private inputs still matters, and rendered diffs should be reviewed for private host information before posting publicly.

## Ideas deliberately not recommended

- **Another module framework, secrets system, niri shell, formatter package, `nh`, `direnv`, `fzf`, or screenshot/OCR tool:** these are already present. Adding equivalents would increase overlap rather than capability; see the existing `modules/`, `profiles/`, and `packages/` trees.
- **Btrfs/impermanence as a casual cleanup:** the desktop root is currently ext4 in [hardware.nix](../../profiles/hosts/cedrus/hardware.nix). Snapshot/ephemeral-root designs need a deliberate storage and recovery migration; they are not a small borrow.
- **Copying desktop decorations or switching to somebody else's Hyprland/Noctalia stack:** most of the value would duplicate the user's existing niri/DMS/Stylix integration.
- **Automatic configuration activation from an update workflow:** the repository explicitly reserves activation for the user.

No configuration, secret, running service, backup repository, or system generation was changed. This report records source-level findings; proposed workflows need implementation and targeted validation before being treated as working features.
