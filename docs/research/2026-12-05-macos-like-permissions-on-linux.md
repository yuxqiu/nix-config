# A macOS-like permission model on Linux

Research date: 2026-12-05. The question: is there a way to get macOS's permission model (every program asks before it reads protected folders or uses the camera, microphone or screen, and the answer is remembered per app) on Linux, and on NixOS in particular? Who is trying to build it?

**Bottom line: not yet. Linux has the pieces, but each covers only one packaging system (snap, Flatpak) or only the network (OpenSnitch). Nothing asks before *any* process, the shell included, reads `~/Documents`.** The closest working system is Ubuntu's permission prompting, which covers snaps only and needs Ubuntu's AppArmor stack. The most promising route for NixOS is the proposed Landlock "supervise" mode, which is not merged.

## What macOS does

- **TCC (Transparency, Consent, and Control) covers every app, sandboxed or not.** Apple's Platform Security Guide calls it "protecting app access to user data". Since macOS 10.15, apps need consent for Desktop, Documents, Downloads, iCloud Drive, network volumes and removable volumes. Camera, microphone, screen recording, Accessibility and others are separate services. ([summary of the guide](https://fullmetalmac.com/cybersecurity/macos-security/transparency-consent-control/); Apple's own guide is at support.apple.com/guide/security, "Protecting app access to user data", not read here [unverified].)
- **The prompt appears when the app first accesses something.** The answer is stored per app in `TCC.db`: one system-wide database and one per user ([HackTricks: macOS TCC](https://hacktricks.wiki/en/macos-hardening/macos-security-and-privilege-escalation/macos-security-protections/macos-tcc/index.html)).
- **Full Disk Access can't be requested by a prompt.** The user adds the app by hand in System Settings, or a management (MDM) profile grants it ([PPPC guide](https://nhimg.org/macos-tcc-pppc-guide)).
- **The shell is covered.** A program started from Terminal counts as Terminal, its "responsible process". So a script run there gets only what Terminal was granted. This is the part Linux lacks entirely. [From memory, unverified here.]
- **It has known weak spots.** SentinelLabs showed that granting a program control of the Finder (Automation) can stand in for Full Disk Access ([SentinelLabs](https://www.sentinelone.com/labs/bypassing-macos-tcc-user-privacy-protections-by-accident-and-design/)). In 2026 Apple began denying access to other developers' app containers by default instead of prompting ([summary](https://www.metirai.com/blog/apple-full-disk-access-ai-agents-macos-security-2026)) [secondary source].

## Linux attempts

| Attempt | What it covers | Asks when the app accesses something | Status | On NixOS |
|---|---|---|---|---|
| Ubuntu permission prompting (snapd + AppArmor) | Snaps' access to home (since Ubuntu 24.10); 26.04 added the audio-record interface | Yes, kernel-level, on unmodified binaries | Experimental; enabled in Security Center or with `snap set system experimental.apparmor-prompting=true` | No: needs snapd and Ubuntu's AppArmor prompting kernel |
| Flatpak + xdg-desktop-portal | Sandboxed apps: files through the file chooser, camera, microphone, screen cast, location | Yes, for portal requests | Mature | Yes (Flatpak is in this repo) |
| Landlock supervise (RFC) | Any process that sandboxes itself or is started under a supervisor | Would be | Proposal; not merged as of mid-2026 | Would work: Landlock needs no store-path policy |
| OpenSnitch | Network connections, per program | Yes | Mature | Yes (in use on cedrus) |

### Ubuntu permission prompting

- **How it works.** AppArmor holds the access and sends a request to snapd. snapd checks its own prompting rules; if none applies, it notifies a prompting client, which asks the user. The reply goes back through snapd to AppArmor, and snapd stores it as a rule the user manages in the Security Center ([Permissions Prompting: A Deep Dive](https://discourse.ubuntu.com/t/permissions-prompting-a-deep-dive/81785), [24.10 introduction](https://discourse.ubuntu.com/t/ubuntu-desktop-s-24-10-dev-cycle-part-5-introducing-permissions-prompting/47963)).
- **It covers only snaps.** snapd adds a `prompt` prefix to allow rules in the snap's own AppArmor profile, so programs that are not snaps are never prompted.
- **Shipped components.** It shipped in 24.10 with snapd 2.65 and AppArmor 4.0 ([9to5Linux](https://9to5linux.com/ubuntu-24-10-to-introduce-user-controlled-permissions-prompts), [OMG! Ubuntu](https://www.omgubuntu.co.uk/2024/09/prompting-client-snaps-ubuntu)). Ubuntu 26.04 redesigned the client and added "Allow/Deny once" ([OMG! Ubuntu, 2026-05](https://www.omgubuntu.co.uk/2026/05/ubuntu-snap-prompting-client-improved)).
- **Upstream status is unclear.** The kernel side is "being upstreamed", and a Canonical developer wrote that "the core features have already landed IIRC" ([Deep Dive](https://discourse.ubuntu.com/t/permissions-prompting-a-deep-dive/81785)). I did not find the merged series [unverified].
- **Stability.** Prompting has caused kernel soft lockups on 6.16+, with fixes still in testing in mid-2026 ([desktop-security-center#211](https://github.com/canonical/desktop-security-center/issues/211)). Too many prompting rules once stopped prompting from being enabled at all ([LP #2127189](https://bugs.launchpad.net/ubuntu/+source/snapd/+bug/2127189)).
- **Why not on NixOS.** AppArmor profiles attach to store paths that change on every rebuild, and nixpkgs ships almost no desktop profiles (`2026-11-26-apparmor-in-nixos-configs.md`).

### Landlock supervise

- **What it proposes.** Tingmao Wang's "[RFC PATCH 0/9] Landlock supervise: a mechanism for interactive permission requests" (March 2025) adds a supervisor mode: when a sandboxed process's access is denied, a supervisor program gets an event through a file descriptor and allows or denies it. That makes just-in-time prompts possible. It includes a demo in the kernel's sandboxer sample and mentions integrating with firejail ([marc.info](https://marc.info/?l=linux-fsdevel&m=174105064226536&w=2), [LSM list](https://ratatoskr.run/linux-security-module/2025/03/305975/t)). The Landlock maintainer called one patch "good for an RFC".
- **Follow-up.** "[RFC] Landlock: mutable domains (and supervisor notification uAPI options)" (2026) lets the supervisor widen a sandbox, so one answer can cover a whole folder instead of waking the supervisor for every access ([thread](https://ratatoskr.run/linux-security-module/2026/02/16285323/t)).
- **Status.** Not merged. The July 2026 "Landlock tracepoints" series still lists supervise as a separate proposal ([cover letter](https://ratatoskr.run/linux-trace-kernel/2026/07/17305477/t)).
- **Why it would suit NixOS.** Landlock rules are paths given at run time, not profiles attached to binaries, so store paths don't matter.
- **The catch.** A process must start inside a Landlock domain; nothing is confined by default. A macOS-like setup would need the session itself (the compositor, the terminal, systemd's user manager) started under a supervisor, so that everything inherits it.

## Measured here (cedrus, kernel 6.18.65)

- Active LSMs: `lockdown,capability,landlock,yama,bpf,ima`. The kernel supports Landlock ABI 7.
- `landrun` 0.2.0 (nixpkgs) confined a shell to one writable folder. Home, `/dev/null` and port 80 were refused; HTTPS with `--connect-tcp 443` and `git commit` worked.
- **The sandbox can be escaped on this kernel.** Pathname Unix sockets are restricted only from ABI 9. Inside the sandbox, a Ping to systemd's user manager over the session bus succeeded, so `systemd-run --user` runs code outside it. UDP is restricted only from ABI 10, and TCP rules match ports, not hosts.
- Any prompt-based Landlock setup needs ABI 9 or later first. Otherwise the session bus, the SSH agent and niri's IPC socket stay reachable. Which kernel release brings ABI 9 was not checked [unverified].

## What would make it work on NixOS

1. **Landlock supervise merged**, plus ABI 9 so sockets are covered.
2. **A supervisor daemon** that shows prompts, stores per-app answers (keyed by store path or by the program's name) and widens domains, like snapd's prompting rules but Landlock-based.
3. **The whole session started under it**, so that a shell started from the terminal is covered like macOS's responsible process. This is the part no Linux project attempts today.
4. Until then, the practical mix is Flatpak with portals for GUI apps, OpenSnitch for the network, and `vm-run` for untrusted code.

## Unresolved

- Whether AppArmor's prompting kernel features are in mainline, and which version.
- Which kernel release brings Landlock ABI 9 (pathname Unix sockets).
- Whether Landlock supervise has a newer revision after the 2026 mutable-domains RFC.
