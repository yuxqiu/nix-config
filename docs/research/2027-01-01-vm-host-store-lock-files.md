# Host Nix lock files in a guest that shares the host store

Research date: 2027-01-01. The question: is there a better way than overlayfs whiteouts (`templates/forge.nix`) to stop the host's leftover `/nix/store/*.lock` files from failing builds in a `forge` guest ("opening lock file …: Permission denied")?

**Bottom line: no option found is better while the guest keeps its own daemon and vm-run stays unprivileged. The problem is known upstream and open, with no fix in Nix 2.36.1. None of the projects checked that share the host store this way handles it.**

## Why the files exist

- Nix opens `<output>.lock` with `O_RDWR|O_CREAT`, mode 0600 ([`unix/pathlocks.cc`](https://github.com/NixOS/nix/blob/2.35.6/src/libstore/unix/pathlocks.cc)).
- It deletes the file only once the output is valid; its comment says that is when deletion is safe. A failed build unlocks without deleting ([`derivation-building-goal.cc`](https://github.com/NixOS/nix/blob/2.35.6/src/libstore/build/derivation-building-goal.cc)). Tested with 2.35.6: a successful build leaves no lock, a failed and an interrupted one each leave one. The lock code in 2.36.1 does the same (read, not run).
- The file is harmless on the host: only a held `flock` counts.
- The host's garbage collector removes them as invalid paths (`gc.cc`; tested on a scratch store). The weekly `nix.gc` therefore bounds their number, but new ones appear with each failed build.
- Upstream: [NixOS/nix#12142](https://github.com/NixOS/nix/issues/12142), open. 2026-10-20: 700+ such files are "a problem when sharing the store read-only with guests that use an overlay store"; the answer: deletion is "best-effort and generally can't be relied upon".

## Options

| Option | Result |
|---|---|
| Whiteouts before the mount (current) | Works. Whiteouts are overlayfs's documented format, and changing the upper layer while unmounted is allowed ([kernel docs](https://docs.kernel.org/filesystems/overlayfs.html)). Locks made on the host after boot are not hidden. |
| `local-overlay-store` ([agentspace](https://github.com/shazow/agentspace/blob/main/SANDBOX.md), [nixidae#375](https://github.com/nixidae/nixidae/issues/375)) | Same error (tested, DECISIONS 2027-01-01). Experimental; the lower store must not change. |
| The host's daemon over vsock ([example](https://github.com/sebastianrasor/nix-config/pull/235)) | Solves locks, staleness and the snapshot. Builds run on the host; fixed-output ones use its network, so that example adds host firewall rules for the `nixbld` group. Those would apply to all the host's own builds too. |
| Host as a binary cache | No shared store, so no locks. Copies the closure (38.4 GiB for cedrus, research 2026-11-30). |
| Host garbage collection before each run | Needs root, deletes more than locks, and the next failed build makes a new one. |
| Patch Nix to delete the lock on failure | Nix's comment gives the reason it does not: a waiting process could then lock a deleted file (it does re-check for that). Running builds would still show locks. Belongs upstream. |
| virtiofsd as root | Opens the locks, but a root process on the host then serves the guest. |

Also seen: [agent-vm](https://github.com/nix-gizmos/agent-vm) uses the same design (read-only share, overlay, database snapshot, unprivileged) and warns against `nix-collect-garbage` in the guest: it writes a whiteout for every host path it wants to delete. The same applies to `forge`.
