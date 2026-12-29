# Mounting disk-image files through udisks

Research date: 2026-11-25. The question: should cedrus require admin authentication for udisks' `org.freedesktop.udisks2.loop-setup`? Today any process running as the logged-in user can attach a disk-image file it controls as a loop device and mount it, with no password. The kernel then parses an attacker-crafted ext4/btrfs/xfs/... image. usbguard does not help because no device is plugged in. The threat model does not rule out kernel exploits. Setup: nixpkgs `619c39f` (2026-11-22), kernel 6.18.64, systemd 262, udisks 2.11.2, libblockdev 3.5.0, polkit 127, gvfs 1.62.0, Nautilus 51.1. Checked live: `pkaction --action-id org.freedesktop.udisks2.loop-setup --verbose` prints `implicit active: yes`, and `/etc/polkit-1/rules.d/` holds only `10-nixos.rules`.

**Bottom line: require `auth_admin_keep` for `loop-setup`. It is the one gate for this whole class of attack, it costs almost nothing on this machine, and it matches where everyone who has looked at the problem ended up. Kernel filesystem maintainers say in-kernel parsing of untrusted images is unsafe. systemd's own image-mounting service, `systemd-mountfsd`, asks for admin authentication before it mounts an unsigned image. openSUSE's "restrictive" polkit profile sets `loop-setup` to `auth_admin`. libguestfs says never to loop-mount untrusted images on the host. ChromeOS never loop-mounts image files at all: it opens `.iso` with a sandboxed FUSE process. No mainstream distro changes the upstream `yes` default, though. For convenience, open ISOs and archives with `fuse-archive` (userspace libarchive, in nixpkgs), ext images with `fuse2fs -o ro`, and anything else with `guestmount` (which runs a VM).** Nothing installed here depends on password-free loop setup: `gnome-disk-image-mounter` and GNOME Disks are not on PATH, and the gvfs udisks2 volume monitor, which would automount the loop device, is not running.

## 1. Upstream udisks: defaults and how a loop device becomes mountable

Shipped defaults in [org.freedesktop.UDisks2.policy.in @udisks-2.11.2](https://github.com/storaged-project/udisks/blob/udisks-2.11.2/data/org.freedesktop.UDisks2.policy.in) (tag commit `caffebe`):

| Action | any / inactive / **active** |
|---|---|
| `loop-setup` "Manage loop devices" ([L183-L193](https://github.com/storaged-project/udisks/blob/udisks-2.11.2/data/org.freedesktop.UDisks2.policy.in#L183-L193)) | auth_admin / auth_admin / **yes**, with the comment "NOTE: this is not a DoS because we are using /dev/loop-control" |
| `loop-delete-others`, `loop-modify-others` ([L197-L215](https://github.com/storaged-project/udisks/blob/udisks-2.11.2/data/org.freedesktop.UDisks2.policy.in#L197-L215)) | auth_admin / auth_admin / auth_admin_keep |
| `filesystem-mount` ([L15-L24](https://github.com/storaged-project/udisks/blob/udisks-2.11.2/data/org.freedesktop.UDisks2.policy.in#L15-L24)) | auth_admin / auth_admin / **yes** |
| `filesystem-mount-system` ([L26-L35](https://github.com/storaged-project/udisks/blob/udisks-2.11.2/data/org.freedesktop.UDisks2.policy.in#L26-L35)) | auth_admin / auth_admin / auth_admin_keep |
| `modify-device` ([L316](https://github.com/storaged-project/udisks/blob/udisks-2.11.2/data/org.freedesktop.UDisks2.policy.in#L316)) | active: **yes** (also `encrypted-unlock`, `eject-media`, `power-off-drive` and others) |

The upstream comment only weighs denial of service. It says nothing about the kernel parsing the image.

**How udisks decides a loop device is "yours".**
- `LoopSetup` takes a file descriptor the caller opened, so the caller needs only its own read access to the file. It checks `loop-setup` with no device object ([udiskslinuxmanager.c#L370-L383](https://github.com/storaged-project/udisks/blob/udisks-2.11.2/src/udiskslinuxmanager.c#L370-L383)) and records the caller's UID in `/run/udisks2/loop` ([#L443-L452](https://github.com/storaged-project/udisks/blob/udisks-2.11.2/src/udiskslinuxmanager.c#L443-L452)). That UID is the D-Bus `Loop.SetupByUID` property.
- `udisks_daemon_util_setup_by_user()` returns TRUE for that loop device, and also for partitions of it ([udisksdaemonutil.c#L534-L618](https://github.com/storaged-project/udisks/blob/udisks-2.11.2/src/udisksdaemonutil.c#L534-L618)).
- A loop device has no `Drive`, so `HintSystem` keeps its default TRUE ([udiskslinuxblock.c#L849-L935](https://github.com/storaged-project/udisks/blob/udisks-2.11.2/src/udiskslinuxblock.c#L849-L935)). A system device would normally need `filesystem-mount-system` (auth_admin_keep). But `Mount` escalates to `-system` or `-other-seat` only `if (!udisks_daemon_util_setup_by_user (...))` ([udiskslinuxfilesystem.c#L1165-L1186](https://github.com/storaged-project/udisks/blob/udisks-2.11.2/src/udiskslinuxfilesystem.c#L1165-L1186)). The owner's loop device therefore falls back to plain `filesystem-mount`, which is `yes`.
- `Resize` and the other `modify-device` paths use the same exemption ([#L2073-L2090](https://github.com/storaged-project/udisks/blob/udisks-2.11.2/src/udiskslinuxfilesystem.c#L2073-L2090)). `setup_by_user` is also consulted in `udiskslinuxencrypted.c`, `udiskslinuxpartition*.c` and `udiskslinuxblock.c`.
- **`loop-setup` is checked in exactly one place** (`grep` over `src/`). Gating it covers mount, resize, format and unlock of user-made loop devices all at once.

**Which kernel parser runs.** If the caller passes no `fstype`, udisks mounts using the blkid-probed type. An explicitly requested type must be on a built-in list or in `/proc/filesystems` or `/etc/filesystems` ([#L520-L566](https://github.com/storaged-project/udisks/blob/udisks-2.11.2/src/udiskslinuxfilesystem.c#L520-L566)). The built-in list includes `hfs`, `hfsplus`, `jfs`, `nilfs2`, `reiserfs`, `f2fs` and `bcachefs` ([#L113-L141](https://github.com/storaged-project/udisks/blob/udisks-2.11.2/src/udiskslinuxfilesystem.c#L113-L141)). On this kernel, `kernel.modules_disabled = 0`, and `/proc/config.gz` builds `jfs`, `nilfs2`, `hfs`, `befs`, `minix`, `ufs`, `vxfs`, `hpfs`, `qnx4`, `omfs` and others as modules. So a crafted image can pull an old, rarely maintained driver into the kernel. Which of these blkid can probe was not checked type by type [unverified].

**Polkit details.** udisks passes `device`, `drive`, `id.type`, `id.usage` and other details to polkit rules ([udisksdaemonutil.c#L870-L920](https://github.com/storaged-project/udisks/blob/udisks-2.11.2/src/udisksdaemonutil.c#L870-L920)). `LoopSetup` passes no object, so a `loop-setup` rule can only look at the subject. A rule that allowlists `id.type` on `filesystem-mount` can be bypassed: the caller may request a different well-known `fstype` than the one probed (code above).

**Upstream discussion.**
- [udisks#1094](https://github.com/storaged-project/udisks/issues/1094) (maintainer tbzatek, 2023, open) proposes factoring the filesystem type into `HintAuto` "to further reduce attack vector by excluding ancient, unmaintained or misc. kernel filesystem drivers".
- [udisks#1239](https://github.com/storaged-project/udisks/issues/1239) (Debian maintainer, 2024, open) is the downstream udev rule described below.
- No upstream issue was found that questions `loop-setup = yes` itself (GitHub issue search for "loop", "polkit", "insecure", "malicious filesystem").

**A real chain through this path.** In [CVE-2025-6019](https://nvd.nist.gov/vuln/detail/CVE-2025-6019) (Qualys, [advisory](https://cdn2.qualys.com/2025/06/17/suse15-pam-udisks-lpe.txt), [oss-security](https://www.openwall.com/lists/oss-security/2025/06/17/4)), an `allow_active` user runs `udisksctl loop-setup --file ./xfs.image --no-user-interaction`, then calls `Filesystem.Resize`. libblockdev mounts the XFS image in `/tmp` without `nosuid`/`nodev`, and a SUID shell inside the image gives root. libblockdev 3.3.1 fixed it ("Don't allow suid and dev set on fs resize", [NEWS @3.3.1](https://github.com/storaged-project/libblockdev/blob/3.3.1/NEWS.rst)). nixpkgs has 3.5.0. This was a userspace bug, but it entered through the same password-free `loop-setup` plus owner exemption.

## 2. What distros and hardened projects do

| Project | `loop-setup` | Image or automount policy | Source |
|---|---|---|---|
| Fedora | upstream (`yes`) | none | [udisks2.spec](https://src.fedoraproject.org/rpms/udisks2/blob/rawhide/f/udisks2.spec) installs only the upstream `.policy` |
| Arch | upstream | none | [PKGBUILD](https://gitlab.archlinux.org/archlinux/packaging/packages/udisks2/-/blob/main/PKGBUILD), no polkit files added |
| Debian 2.12.0-1 / Ubuntu devel | upstream | `70-insecure-fs.rules` sets `UDISKS_AUTO=0` for affs, ecryptfs, efs, hfs, hfsplus, jffs2, jfs, qnx6 and sysv, because they are "Orphan"/"Odd Fixes" in MAINTAINERS. This stops **automount only**; an explicit mount still works. | [udisks2.insecure-fs.udev](https://sources.debian.org/src/udisks2/2.12.0-1/debian/udisks2.insecure-fs.udev/), changelog 2.10.1-8 (2024-07-03); [Ubuntu copy](https://git.launchpad.net/ubuntu/+source/udisks2/tree/debian/udisks2.insecure-fs.udev?h=ubuntu/devel) |
| openSUSE | `standard`/`easy`: `auth_admin:auth_admin:yes`. **`restrictive`: `auth_admin`** (also for `filesystem-mount` and `modify-device`) | admins pick a profile | [profiles/standard L113](https://github.com/openSUSE/polkit-default-privs/blob/9bb2921f5045348d04b02d9bbdf8a50c5b2aff21/profiles/standard#L113), [profiles/restrictive L113](https://github.com/openSUSE/polkit-default-privs/blob/9bb2921f5045348d04b02d9bbdf8a50c5b2aff21/profiles/restrictive#L113) |
| NixOS | upstream | the module adds no polkit rules | [udisks2.nix @619c39f](https://github.com/NixOS/nixpkgs/blob/619c39f6eac5d1ed6b8f073a9414baf7034b2356/nixos/modules/services/hardware/udisks2.nix) |
| secureblue | upstream (no udisks polkit rule in the repo) | GNOME `automount=false`, `automount-open=false` ([gschema override](https://github.com/secureblue/secureblue/blob/353366bb6d031e66fc565b0b101a8a069f32fcdb/files/gschema-overrides/zz1-secureblue.gschema.override#L21-L23)). `install … /bin/false` for unused filesystems, including cramfs, freevxfs, jffs2, hfs, hfsplus, squashfs, udf, jfs, minix, nilfs2, ufs and sysv, plus `cdrom`/`sr_mod` ([modprobe.d/secureblue.conf](https://github.com/secureblue/secureblue/blob/353366bb6d031e66fc565b0b101a8a069f32fcdb/files/system/usr/lib/modprobe.d/secureblue.conf#L57)) | |
| Kicksecure / Whonix (security-misc) | upstream (no udisks rule) | Disables uncommon filesystem modules "to reduce attack surface" (adfs, affs, befs, cramfs, freevxfs, hfs, hfsplus, jffs2, jfs, minix, nilfs2, ocfs2, reiserfs, romfs, sysv, udf, ufs, ...). Optionally refuses writes to mounted block devices. | [30_security-misc_disable.conf](https://github.com/Kicksecure/security-misc/blob/9535bf8e9c37bb65d1b4cabb39b7f6bc5ee9f29f/etc/modprobe.d/30_security-misc_disable.conf%23security-misc-shared#L128-L163), [README](https://github.com/Kicksecure/security-misc/blob/9535bf8e9c37bb65d1b4cabb39b7f6bc5ee9f29f/README.md#L276-L278) |
| Tails | upstream. Tails *loosens* udisks: `open-device` → YES for `amnesia` | | [org.boum.tails.rules @9ce2a4c](https://gitlab.tails.net/tails/tails/-/blob/9ce2a4c9f99b8b9827a1f8607040ab6d1ea94d6d/config/chroot_local-includes/etc/polkit-1/rules.d/org.boum.tails.rules) |
| Qubes | n/a | An image becomes a loop device *inside a qube* and is attached with `qvm-block` to another qube, whose kernel parses it. dom0 never parses it. | [block storage docs](https://doc.qubes-os.org/en/latest/user/how-to-guides/how-to-use-block-storage-devices.html) |
| ChromeOS (cros-disks) | no loop mounting of files | `.iso`, `.7z`, `.tar`, ... open through **fuse-archive in a minijail sandbox** ([archive_manager.cc @613a023](https://chromium.googlesource.com/chromiumos/platform2/+/613a0235a3c448d900c41a6f4c5890f21d853b15/cros-disks/archive_manager.cc)). `DiskManager` mounts only `/dev`/`/sys` sources with a fixed list of filesystems (vfat; exfat and ntfs in kernel or sandboxed FUSE; iso9660/udf read-only; hfsplus; ext2-4 "unofficially") ([disk_manager.cc](https://chromium.googlesource.com/chromiumos/platform2/+/613a0235a3c448d900c41a6f4c5890f21d853b15/cros-disks/disk_manager.cc)). | |
| GrapheneOS-style desktop efforts | none found [unverified: no desktop project with a policy here was located] | | |

**The closest precedent is in systemd itself.** `systemd-mountfsd` mounts images for unprivileged clients. Its polkit policy sets `io.systemd.mount-file-system.mount-image` to `allow_active=yes`, but **`mount-untrusted-image` to `auth_admin`**: "If the image cannot be mounted via the regular action because it is not signed by a recognized key, we'll try this action" ([policy @v262](https://github.com/systemd/systemd/blob/v262/src/mountfsd/io.systemd.mount-file-system.policy)). Without that authorization it applies `image_policy_untrusted`, which requires root and `/usr` to be dm-verity signed or absent ([mountwork.c#L59-L66](https://github.com/systemd/systemd/blob/v262/src/mountfsd/mountwork.c#L59-L66)). Images are "trusted" only if they sit in admin-owned directories or carry a recognized verity signature ([systemd-mountfsd.service(8)](https://www.freedesktop.org/software/systemd/man/262/systemd-mountfsd.service.html)). udisks has no such distinction. (`systemd-mountfsd.socket` is not enabled on this machine.)

## 3. The kernel's position

- Ted Ts'o (ext4), 2018: "allowing untrusted 'container roots' the ability to mount arbitrary block device file systems is insanity". On syzbot image reports: "I've largely written them off". Darrick Wong (then XFS maintainer): "Agreed." ([LKML, "Re: BUG: Mount ignores mount options"](https://lkml.iu.edu/1808.1/02499.html)).
- Darrick Wong, 2025 cover letter for fuse4fs/iomap: "Most filesystem drivers are seriously vulnerable to metadata parsing attacks, as syzbot has shown repeatedly over almost a decade of its existence. Faulty code can lead to total kernel compromise". The proposal is to move parsing into an unprivileged, namespaced FUSE server ([RFC v5, 2025-09-15](https://lwn.net/ml/all/20250916000759.GA8080@frogsfrogsfrogs/); lore was behind a bot wall, so this links LWN's verbatim mail archive).
- In-tree XFS docs complain about "Fuzz Kiddiez" spraying exploit code for fuzzed on-disk artifacts ([xfs-online-fsck-design.rst @v6.18](https://github.com/torvalds/linux/blob/v6.18/Documentation/filesystems/xfs/xfs-online-fsck-design.rst#L607-L616)). No statement of a supported "malicious image" threat model was found in `Documentation/filesystems/` or `Documentation/process/` at v6.18 (grep for untrusted, malicious, crafted).
- libguestfs: "You should never mount an untrusted guest filesystem directly on your host kernel (eg. using loopback or kpartx)" ([guestfs-security(1)](https://libguestfs.org/guestfs-security.1.html)).

**`CONFIG_BLK_DEV_WRITE_MOUNTED` does not help here.** Jan Kara's commit adds the option against syzbot's "corrupt block device under a mounted filesystem" crashes. It says it "only prevents modification of the particular block device's page cache … The actual device content can still be modified by other means - e.g. … by doing writes through devices lower in the storage stack (e.g. in case loop devices … are involved)" ([ed5cc702d311](https://github.com/torvalds/linux/commit/ed5cc702d311c14b653323d76062b0294effa66e); Kconfig help at [block/Kconfig#L77-L95 @v6.18](https://github.com/torvalds/linux/blob/v6.18/block/Kconfig#L77-L95)). The attacker owns the backing file and can rewrite it under the mount. This kernel has `CONFIG_BLK_DEV_WRITE_MOUNTED=y`.

**Trusted images today mean signed images.** dm-verity or fs-verity plus a signature, as `systemd-mountfsd` and `--image-policy` enforce. Nothing in the kernel makes the ext4, btrfs or xfs parsers safe against a hostile image.

Crafted-image kernel bugs (NVD):
- [CVE-2023-2124](https://nvd.nist.gov/vuln/detail/CVE-2023-2124): XFS out-of-bounds access when "a user restores an XFS image after failure (with a dirty log journal)… crash or potentially escalate their privileges".
- [CVE-2022-1184](https://nvd.nist.gov/vuln/detail/CVE-2022-1184): ext4 use-after-free in `dx_insert_block()`.
- [CVE-2023-4273](https://nvd.nist.gov/vuln/detail/CVE-2023-4273): exFAT stack overflow while rebuilding long file names from directory entries.
- [CVE-2022-48502](https://nvd.nist.gov/vuln/detail/CVE-2022-48502): ntfs3 "does not properly check for correctness during disk reads", out-of-bounds read.
- The userspace chain [CVE-2025-6019](https://nvd.nist.gov/vuln/detail/CVE-2025-6019) above.

(NVD rate-limited keyword searches, so no 2024–2026 kernel-CNA examples are listed. Many exist [unverified count].)

## 4. Keeping image access convenient without kernel parsing

| Tool | Parses in | Covers | Status on this nixpkgs |
|---|---|---|---|
| `fuse-archive` | userspace (libarchive) as the user, via setuid `fusermount3` | ISO9660, zip, 7z, tar*, ... | 1.24. ChromeOS uses it for `.iso` |
| `fuse2fs -o ro` / `fuse4fs` | userspace (e2fsprogs) | ext2/3/4 | e2fsprogs 1.47.4 ([fuse2fs.1 @v1.47.4](https://github.com/tytso/e2fsprogs/blob/v1.47.4/misc/fuse2fs.1.in)) |
| `squashfuse` | userspace | squashfs | 0.6.5 |
| `guestmount` (libguestfs) | a kernel inside a qemu appliance, run as the user | everything Linux supports (btrfs, xfs, LVM, LUKS, ...) | 1.56.2; slow start-up |
| `bsdtar -xf` / `7z x` | userspace | ISO, archives (extract instead of mount) | available |
| `fuseiso` | — | — | **removed** from nixpkgs ("unmaintained upstream, and depends on fuse2") |
| gvfs `archive://` backend | userspace libarchive | ISO, archives | the `archive` option is deprecated and off by default in gvfs 1.62 ([meson_options.txt#L9](https://gitlab.gnome.org/GNOME/gvfs/-/blob/1.62.0/meson_options.txt#L9)); the nixpkgs build ships no `archive.mount` |

A bug in a FUSE parser running as the user gives the attacker only the user's uid, which a same-uid attacker already has. FUSE itself is `FS_USERNS_MOUNT` kernel code with its own (smaller) attack surface.

**Nautilus.** Nautilus does not call `LoopSetup` itself. Its "Open With Disk Image Mounter" is the desktop file `gnome-disk-image-mounter.desktop` from gnome-disk-utility (`MimeType=application/x-cd-image;application/x-raw-disk-image;`, `NoDisplay=true`) ([desktop.in @46.1](https://gitlab.gnome.org/GNOME/gnome-disk-utility/-/blob/46.1/data/gnome-disk-image-mounter.desktop.in)). That tool calls `LoopSetup` read-only by default and leaves mounting to "the desktop automounter" ([main.c#L202-L234](https://gitlab.gnome.org/GNOME/gnome-disk-utility/-/blob/46.1/src/disk-image-mounter/main.c#L202-L234)). The automounter is gvfs, which sets `should_automount` for any loop device whose `SetupByUID == getuid()` ([gvfsudisks2volume.c#L473-L481 @1.62.0](https://gitlab.gnome.org/GNOME/gvfs/-/blob/1.62.0/monitor/udisks2/gvfsudisks2volume.c#L473-L481)). With a stock GNOME stack, double-clicking an `.iso` therefore ends in a kernel mount. Nautilus "Extract" uses gnome-autoar, whose MIME list has no ISO type ([autoar-mime-types.c @0.5.2](https://gitlab.gnome.org/GNOME/gnome-autoar/-/blob/0.5.2/gnome-autoar/autoar-mime-types.c#L26-L50)). To get a FUSE path from Nautilus, ship a user desktop entry for `application/x-cd-image` whose `Exec` runs `fuse-archive %f "$XDG_RUNTIME_DIR/iso/<name>"` and opens the mount point. That entry is a sketch and was not tested here [unverified].

**What breaks if `loop-setup` needs auth.** udisks requests interactive authorization unless the caller passes `auth.no_user_interaction` ([udisksdaemonutil.c#L774-L794](https://github.com/storaged-project/udisks/blob/udisks-2.11.2/src/udisksdaemonutil.c#L774-L794)).
- `udisksctl loop-setup`, `gnome-disk-image-mounter` and GNOME Disks "Attach Disk Image" get a polkit prompt. On NixOS that means the user's own password, because `adminIdentities` defaults to `unix-group:wheel` ([polkit.nix#L87-L89](https://github.com/NixOS/nixpkgs/blob/619c39f6eac5d1ed6b8f073a9414baf7034b2356/nixos/modules/security/polkit.nix#L87-L89)).
- Scripts using `--no-user-interaction` fail.
- Mounting the loop device afterwards needs no second prompt, because of the owner exemption.
- `auth_admin_keep` is scoped to the calling process, or to a sibling with the same parent, cgroup and controlling tty. Another app cannot reuse a cached authorization ([polkitbackendinteractiveauthority.c#L3191-L3413 @127](https://github.com/polkit-org/polkit/blob/127/src/polkitbackend/polkitbackendinteractiveauthority.c#L3191-L3413)).
- On cedrus today, nothing visible breaks: `gnome-disks` and `gnome-disk-image-mounter` are not installed, and there is no gvfs udisks2 volume monitor process (checked with `ps` and `which`).

## 5. Unprivileged mounts in Linux 6.18

`mount_capable()` needs `CAP_SYS_ADMIN` in the initial namespace unless the filesystem type sets `FS_USERNS_MOUNT` ([fs/super.c#L690-L696 @v6.18](https://github.com/torvalds/linux/blob/v6.18/fs/super.c#L690-L696)). At v6.18 (commit `7d0a66e`) the only `FS_USERNS_MOUNT` types are:
- fuse ([fs/fuse/inode.c#L2141](https://github.com/torvalds/linux/blob/v6.18/fs/fuse/inode.c#L2141))
- overlayfs ([super.c#L1581](https://github.com/torvalds/linux/blob/v6.18/fs/overlayfs/super.c#L1581))
- proc, sysfs, devpts, ramfs
- tmpfs/shmem ([mm/shmem.c#L5340](https://github.com/torvalds/linux/blob/v6.18/mm/shmem.c#L5340))
- mqueue, bpf, cgroup/cgroup2/cpuset, binfmt_misc, binderfs

**No block-device filesystem** (ext4, btrfs, xfs, vfat, iso9660, erofs, squashfs) is on the list. A user namespace cannot mount any of them. `/dev/loop-control` and `/dev/loop*` are `root:disk 0660`, and the user is not in `disk`. `/etc/fstab` has no `user` entries for loop mounts. That leaves **udisks as the unprivileged path to kernel parsing of a user-supplied image** on this machine. The others would be `systemd-mountfsd` (not enabled, and it asks for auth on unsigned images) and any other setuid or root helper (`/run/wrappers/bin` holds `mount`, but only fstab `user` entries let users through it).

## 6. Recommendation for cedrus

1. **Gate `loop-setup`** with a rule in `security.polkit.extraConfig`: `if (action.id == "org.freedesktop.udisks2.loop-setup") return polkit.Result.AUTH_ADMIN_KEEP;`.
   - Why: one check covers mount, resize, format and unlock of user-made loop devices (§1). It matches openSUSE `restrictive` and systemd-mountfsd's treatment of unsigned images.
   - Cost: a password prompt per image attach. Nothing installed today relies on password-free setup.
   - Leave `filesystem-mount` alone. It also governs USB sticks, which usbguard already gates.
2. **Use FUSE for routine access**: `fuse-archive` for ISOs and archives, `fuse2fs -o ro` for ext images, `guestmount` for btrfs, xfs or LVM. Add an `application/x-cd-image` desktop entry if you want double-click. Enter the password only when kernel-speed or read-write access is really needed, and only for images you trust.
3. **Optional defence in depth**, following Kicksecure and secureblue: `install <fs> /bin/false` in `boot.extraModprobeConfig` for filesystems you never use (hfs, jfs, nilfs2, befs, minix, ufs, freevxfs, hpfs, qnx4, omfs, efs, adfs, affs, sysv, cramfs, romfs, ...). This also shrinks the USB-stick attack surface. Keep udf and iso9660 if you read optical media or ISOs in-kernel.

Rejected options:
- `CONFIG_BLK_DEV_WRITE_MOUNTED=n`: it does not cover loop backing files (§3).
- An `id.type` allowlist on `filesystem-mount`: the caller-chosen `fstype` bypasses it (§1).
- Gating only `filesystem-mount` for `/dev/loop*`: `modify-device` paths such as Resize still mount internally (CVE-2025-6019).

Limits:
- The gain is real only if other same-uid-to-root paths are closed. A same-uid attacker on a `wheel` account can also wait for a `sudo` or polkit prompt and imitate it [general concern, not tested here].
- The password protects against silent abuse, not against the user approving a malicious image.
