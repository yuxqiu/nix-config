# Threat model

This document says what the hosts in this flake defend against, what they
accept, and where the line between trusted and untrusted code is. The
principles apply to every host. The host sections say how each host applies
them.

| Host | Role |
| --- | --- |
| **cedrus** | The desktop. |
| **dracaena** | A headless cloud server that runs coding agents. It is reachable from the internet. |
| **ficus** | A Raspberry Pi at home, used as a Tailscale exit node. It is reachable from the LAN and the tailnet. |

## Trust line

The line is how code arrives, not whether it is malicious.

**Trusted: software the flake installs, and the state it keeps.**

- This software is pinned and comes from nixpkgs or chosen sources.
- It changes only by an update that shows up as a diff.
- Examples: apps, shells, the compositor and desktop shell, and Home Manager
  CLI tools.
- Trusted means well-intentioned, not unbreakable (see *Exploited trusted
  software*).
- A program's kept state (settings, plugins, profiles) is trusted with the
  program (see *Owner responsibilities*).

**Untrusted: everything else.** In particular:

- Nix packages the flake does not install (`nix run nixpkgs#…`,
  `nix shell`, other flakes).
- Package managers (`npm`, `pnpm`, `pip`/`uv`, `cargo`, `go`) and the
  install and build scripts they run.
- A project's own scripts and tests, especially in repositories written by
  someone else.
- Downloaded binaries, `curl | sh`, and games.
- Commands a coding agent runs after it reads untrusted content (web pages,
  issues, repository files).

**Untrusted code runs isolated, never directly in the user's session.** It
runs in a sandbox, container, or VM, or on a machine set aside for it (see
*Server*). Containers and namespace sandboxes share the host kernel. Choose a
VM when a kernel exploit is a concern.

## Desktop (cedrus)

### Assets

- The password manager session and its local key in the kernel keyring.
  `pass-ssh` uses a login of its own, which the user's processes cannot read
  (`modules/cli/pass-ssh.nix`). It starts from a session that they can spoof
  (see *Goals*), and the sudo password is typed there.
- The SSH keys, against unauthorized use.
- Browser sessions and cookies.
- API keys and other secrets.

### Goals

**Met: code running as the user cannot become root without
authentication.**

- No group is root-equivalent (Docker is rootless).
- Only root is a trusted Nix user.
- Attaching a disk image as a loop device needs admin authentication.

**Met: code running as the user cannot change how the machine connects
without admin authentication.**

- The user is not in `networkmanager`.
- Creating or editing any NetworkManager profile needs admin authentication.
  Profiles are kept, and a profile can carry DNS, a VPN, or a proxy.
- `resolvectl` also needs admin authentication.
- Connecting to saved profiles does not.

**Met: in cedrus's `proxy` specialisation, only Xray sends to the internet
over a physical link.**

- An nftables table rejects everyone else's packets there, also while Xray is
  down (`profiles/hosts/cedrus/xray.nix`).
- Not covered: LAN devices are reached directly, `direct` rules in Xray's own
  config leave unproxied, and root can remove the table.
- Entering or leaving `proxy` has a short gap in which traffic is direct.

**Met: what code running as the user leaves outside kept paths is gone at the
next reboot.**

- `/` is a tmpfs, so the following do not survive: autostart entries,
  `environment.d`, user units, the user Nix profile, and the session
  environment.
- Home Manager re-creates its dotfiles at every boot.

**Met: the application firewall fails closed.**

- OpenSnitch denies unmatched connections whenever its UI is not answering.
- It is not a boundary against code running as the user, because that code
  can stop the UI.

**Accepted: kept paths are writable by the user.**

- What code running as the user changes in kept paths survives reboots.
- Several kept paths hold state that runs code or picks routes: agent
  settings and plugins, the Firefox profile, Steam games, and
  Docker images. That state is trusted with its program (see *Owner
  responsibilities*).
- Kept paths are narrowed to data where that is cheap, as for ssh
  (`known_hosts` only).

**Accepted: code running as the user can read and inject input in the
session.**

- niri trusts unsandboxed clients: any of them can inject input and read
  every key, probably also at the lock screen.
- No process of the user can read keyboards, mice or touchpads from
  `/dev/input` (below niri) or open `/dev/uinput` (no injecting on the
  console or outside niri): no group grants them, and systemd's default
  `uaccess` rules cover only joysticks and a few `hidraw` classes
  (hardware wallets, 3D mice, AV controllers and lights).
- **TODO:** revisit when NixOS supports confining the session with AppArmor
  or SELinux.

### Exploited trusted software

Hostile input can still break trusted software. Two things matter: how much
untrusted input an app parses, and whether the app has its own sandbox.

- Browsers rely on their own sandbox.
- Chosen desktop apps on cedrus run in a sandbox
  (`modules/desktop/nix-bwrapper/`): chat and video calls, and viewers and
  editors for documents, images and videos. An app sees its own data, the files
  opened with it, and the folders and devices its module grants.
  - Loupe, LibreOffice, Inkscape and File Roller get the whole folder of an
    opened file, to read and write, until the session ends; not the home
    directory, a hidden folder or another user's, whose files are shared alone.
    A document that
    takes one over reaches everything in that folder, such as a repository's
    Git hooks.
  - Every app shares the host's kernel, and gets the GPU and the desktop portals.
  - An app with the network (Slack, Zoom, OBS, LocalSend) shares the host's: it
    reaches local services and the tailnet.
  - Image decoders in Loupe, Snapshot and File Roller cannot open the user's
    files. Foliate renders books without a second sandbox
    inside; it has no network.
- Not sandboxed: every other app started in the session, such as sioyek, the
  default PDF viewer. Untrusted PDFs belong in Folio.

### Owner responsibilities

- **Review deployments.** Every host applies the configuration repository as
  root. A change that any process writes into the repository becomes root on
  the next deploy. The owner checks the diff before deploying.
- **Vet what is installed and kept.** Installed programs and their kept state
  are trusted together.
  - By design, many programs run code or choose network routes from their own
    state: agent hooks and MCP servers, browser extensions and proxy
    settings, and plugins.
  - Anything running as the user can change that state.
  - The owner decides which programs to install and what state to keep for
    them. The owner checks that state when something untrusted may have
    reached it.
- **Isolate untrusted code.** Per the trust line, untrusted code goes into a
  sandbox, container, or VM, chosen for how hostile the code may be. Code run
  in a normal shell gets everything the user can reach, including the assets.

### Throwaway VMs (vm-run)

`vm-run` starts a microVM from a template for untrusted code, mainly coding
agents and the commands they run. Each VM is discarded when its session ends.

**Goals:**

- **Little reach into the host.** QEMU and its file servers run as the
  calling user, without root, inside their own namespaces. A guest gets only:
  - the directories mapped into it for the run, read-write or read-only;
  - the template's storage, if it has one (below);
  - with the `forge` template, the host's Nix store, read-only, and a copy of
    its store database.

  The network reaches the internet but not the host's own services, the LAN
  the host is on when the VM starts, or the tailnet.
- **Less fingerprinting and telemetry from agent tools.** The agents'
  telemetry settings are the same as on the host (Claude Code's telemetry
  and error reporting are off, and so are Codex's analytics). Guests use
  the same user and UID. QEMU uses the named CPU model the host sets. Agents
  have their own logins and install IDs, separate from the host's.

  Guests share common defaults where possible to reveal less about the
  host. All use the hostname `nixos` and the machine ID derived from it.
  The launcher passes a fixed SMBIOS UUID, but the offline QEMU guest
  on cedrus exposes no product UUID in sysfs. Networked guests use QEMU's
  default MAC address.
  Keeping these values stable helps preserve device-bound logins. Their
  combination can still identify this configuration.

  Each run gets a fresh SSH key pair for authentication and a random
  vsock CID so the launcher can address that VM.

**Template storage:** the `agent` and `forge` templates share one storage
directory on the host. It keeps the agents' logins, install IDs, history and
the settings they write across runs. Files from the owner's configuration are
laid over it, read-only, inside each VM and are not written to it, except
Codex's `config.toml`, which Home Manager writes as a merged file at boot. The
other templates keep nothing.

**Not a goal:**

- **Unlinkable runs.** The kept install IDs and logins let a provider link
  every agent run with every other one. Signing in with the owner's account
  links the VMs to the owner anyway.

**Accepted risks:**

- **A hijacked agent can read and change the template storage.**
  - **Read:** it can read the VM logins and send them out over the internet.
  - **Change:** it can plant state that later runs act on, such as MCP
    servers, hooks or plugins. Those later runs may include `forge` runs on
    this flake.
  - **What contains it:** the damage stays inside VMs. When an agent may have
    been hijacked, the owner deletes the storage directory and logs in again.
- **Writes to mapped directories reach the host.** Git hooks, `.envrc` and
  build scripts written there run on the host once the owner uses that
  directory on the host. Map a directory read-only unless the agent must
  write to it, and review what it wrote before running it on the host.
- **A session started with `-A` can use the owner's SSH keys.** `vm-run -A`
  or `vm-run attach -A` forwards the owner's agent to that one session (off
  by default; the other sessions and vm-run's own connections never forward
  it). While it lasts, any process in the guest, a hijacked agent included
  (the guest user has passwordless sudo), can ask for a signature with any
  key in the agent: logins to the owner's servers, pushes, signed commits.
  No key material leaves the host (ssh_config(5), `ForwardAgent`).
  - **What contains it:** sshure asks in the `vm-run` terminal before every
    signature, naming the guest only by its per-run host key, not by what
    the signature is for. A prompt the owner did not expect is answered no.
- **Anything a guest can read can be sent out.** This includes mapped
  directories, the storage and, in `forge`, the host's store. The store is
  readable by every user on the host anyway.
- **The network rules are fixed when the VM starts.** A LAN that the host
  joins later is blocked only where a fixed non-public address range covers
  it. New globally addressed IPv4 and IPv6 prefixes stay reachable; both
  cases were reproduced with disconnected fixtures. The owner stops VMs
  before changing networks and restarts them afterward. There is no
  automatic network-change guard.
- **An escape from the guest lands in the user's session or the kernel.** An
  exploit in QEMU or virtiofsd runs as the calling user (limited by its
  namespaces) and reaches what that user can reach. An exploit in KVM runs
  in the host kernel and controls the host.

## Server (dracaena)

### Exposure

| Where | What |
| --- | --- |
| Internet | SSH: key-only, with passwords and keyboard-interactive off. Root can log in with the owner's key. UDP 60000-61000: a running mosh session, which takes only packets encrypted with the key it got over SSH. |
| Internet | The ports that a proxy server and its certificate renewal use. |
| Tailnet | The agent web UIs (Paseo, Rex), served only there and without a login. |

### Assets

- The proxy server's configuration (its client credentials).
- The host's tailnet membership (its auth key).
- The two items above are sops secrets owned by root. The agent account
  cannot read them.
- The coding agents' provider logins and the bot account's `gh` login in the
  agent account's home.
- Work in progress in the agent account.
- The SSH keys loaded into the agent account's ssh-agent, and the Proton Pass
  login while `pass-ssh` runs.

### How untrusted input is contained

The account and the machine isolate agent-run commands.

- Agents run as `bot`: key-only login and no sudo. SSH keys the owner
  loads are only in the ssh-agent's memory (see *SSH keys for agents*). The
  GitHub login of `gh` is stored in the account's home.
- Work leaves the server when the desktop fetches it over the tailnet, or when an
  agent pushes with a key the owner loaded or with the login of `gh`.
- Inside that account, agent-run commands can read the provider logins, the
  GitHub login and the work in progress. This risk is accepted, so nothing else of value is
  kept there.
- When the desktop fetches work, it pulls Git objects, not configuration or
  hooks. The owner reviews such work before running or merging it. What
  agents push to GitHub does not wait for that (see *SSH keys for agents*).

### Accepted risks

- A hijacked agent can take the GitHub login of `gh` and use it anywhere, until the
  owner revokes it on GitHub. It belongs to the bot's own account, and gives read
  and write access to every repository that account can reach, private ones
  included, and lets it comment and open pull requests as
  the bot. The agents need it to maintain private projects.
- The agent account's kept state (agent logins, Paseo data, Rex sessions) survives
  reboots like any kept state. Paseo's schedules are part of it, so a hijacked
  agent can leave one that starts agents again after a reboot. Everything else
  a hijacked agent leaves is gone at the next reboot (root on tmpfs). On this
  server, reboots are rare.
- Paseo's plugins run unsandboxed in the daemon, as the agent account, and in the
  apps that connect to it. Their versions are pinned, but an update brings in
  their authors' new code without a review.
- Paseo and Rex give a shell in the agent account without a login. For both, the
  tailnet's access rules decide who can connect. Paseo also answers on the
  server's own loopback address, so every process on the server can use it. The
  proxy connects where its clients on the internet ask, but refuses private
  addresses, the tailnet's included. This is its own default: a `firewall` rule
  in its secret config that allows them, or a `socks` or `http`
  inbound, would open both UIs to its clients. Traffic it hands to WARP is not
  checked; whether WARP connects to this server's own addresses is not
  tested.
- A compromised agent account can reach whatever the tailnet lets dracaena
  reach, including services on the desktop. Tailnet access rules are managed
  outside this flake.
- A local privilege escalation (kernel exploit) from the agent account gets
  root on the server. With root come the proxy credentials and the tailnet
  identity.
- For vulnerabilities in the internet-facing services (SSH, the proxy), the
  only mitigation is to keep the services updated and key-only.

### SSH keys for agents

The owner loads SSH keys from Proton Pass into `bot`'s ssh-agent with
`pass-ssh` (`modules/cli/pass-ssh.nix`). It logs in to Proton Pass on the
server for the minutes this takes, through `pass-fetch`
(`packages/pass-fetch.nix`), which `sops-update` and `sops-update-key` also use
for the admin key on the desktop.

**Met: the agent account's processes cannot read the Proton Pass login.** It
opens every vault, not only the SSH keys. It lives in a system unit with a user
of its own, and systemd logs it out when the unit stops, also after a signal or
a crash. `checks.<system>.pass-ssh` shows that the same attack reads the login
when the unit runs as the agent account.

**Accepted:**

- **A hijacked agent can use the loaded keys.** The ssh-agent signs for any
  process of the account, without asking, until the keys are removed. It does
  not give a loaded key out.
- **An account hijacked before the keys are loaded can take them.** The
  ssh-agent is the account's own process: another one can listen on its socket
  and receive the keys that `pass-ssh` adds. Only the keys named in that run are
  lost, not the login.
- **A hijacked agent can read the private `nix-secrets` repository**, with the
  bot's login key or the login of `gh`: updating this flake's inputs there needs it. This
  flake reads only the proxy's domain and the ACME email from it.
- **A hijacked agent can push to this repository**, and agents
  push to `main` without a review by the owner. What is there runs as root on a host once
  the owner switches it, so reading the new commits before a switch is the only
  check by a person. The same holds for the projects the bot can push to.
- **Root on the server can read the login while it exists**, so a kernel exploit
  in those minutes reaches every vault.

The owner's part:

- Load only keys made for the agents, with no more access than they need.
- Make the bot a collaborator only where agents should work: both the login key
  and `gh` reach every repository of its account.
- Run `pass-ssh` as root over ssh (`ssh -t root@dracaena pass-ssh …`). A
  hijacked account controls its own shells: one of those could show a login link
  of its own, and approving it would hand over Proton Pass.

## Exit node (ficus)

### Exposure

| Where | What |
| --- | --- |
| LAN (Ethernet, or any Wi-Fi network it has joined) | SSH: key-only, with passwords and keyboard-interactive off. Root can log in with the owner's key. UDP 60000-61000: a running mosh session, which takes only packets encrypted with the key it got over SSH. |
| Tailnet | The same SSH and mosh. Exit-node traffic from tailnet devices that pick ficus. |
| USB-C port, HDMI and keyboard | A root login prompt that asks for root's password (`profiles/hosts/ficus/console.nix`, `password.nix`). |

### Assets

- The host's tailnet membership (its auth key, a sops secret owned by root,
  and the node identity in `/var/lib/tailscale`).
- Traffic that tailnet devices send through it while it is their exit node.
  ficus sees that traffic as the ISP would (mostly TLS).

### Accepted risks

- SSH is open to every LAN device, so that the Pi can still be reached when
  Tailscale is down. Only keys are accepted. On a Wi-Fi network ficus joins
  away from home, that includes every device on that network.
- The microSD card is not encrypted. Anyone who takes the card gets the age
  key (so the tailnet auth key) and the Tailscale node identity. It also
  holds the passwords of saved Wi-Fi networks in plain text
  (`/etc/NetworkManager/system-connections`). And it holds the hash of
  root's password, open to offline cracking: the password must be long
  and used nowhere else. The console login itself adds no access beyond
  holding the Pi, since whoever holds it can take the card. The remedy
  is to remove the node in the admin console and rotate its key.
- A compromised ficus can reach whatever the tailnet lets it reach, and it
  sees the traffic of any device that uses it as an exit node. Tailnet access
  rules are managed outside this flake.

## Out of scope (accepted, all hosts)

- A compromised package or flake input that the flake installs. Packages that
  the flake does not install are untrusted (see *Trust line*).
- Anything already running as root.
- Physical access. USB device allow-listing covers part of it. The desktop's
  persistent filesystem (`/persist` and `/nix`) is inside LUKS2, which
  protects it while the machine is off. A running or suspended machine holds
  the key in memory, and the boot partition (kernel, initrd) is not
  encrypted, so someone who can tamper with it before the next boot is not
  stopped.
- Malware already running as the user with persistence.
