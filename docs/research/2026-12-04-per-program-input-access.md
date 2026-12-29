# Per-program access to input devices and uinput (2026-12-04)

Question: can one program get `/dev/input/event*` (read) or `/dev/uinput` (inject) without every other process of the same user getting it too?

Short answer: not for a program the user starts. The working boundary is a uid (or a root-defined system unit the user cannot change). On niri, unsandboxed host programs can already inject keyboard/pointer input and, by source reading, read keystrokes; see "niri" below. Live check on cedrus (2026-12-04): an ordinary same-uid client reads hardware keystrokes, and so does an eavesdropping `dbus-monitor`; the lock-screen case is still untested (see "Test in a real session").

## Kernel facts (torvalds/linux v6.18 source)

- Reopening `/proc/<pid>/fd/N` re-checks the device inode's permissions (`fs/namei.c` `may_open` → `inode_permission`); readlink only needs `PTRACE_MODE_READ_FSCREDS`, which Yama does not restrict. Observed on a test machine: reopen `EACCES` for both descendant and non-descendant holders.
- `pidfd_getfd` needs `PTRACE_MODE_ATTACH_REALCREDS` (`kernel/pid.c`); Yama scope 1 blocks it for non-descendants (observed `EPERM`), but a parent may take fds from its own child (observed ok).
- So whoever starts a program (or can change its unit, `LD_PRELOAD`, binary or `$HOME` config) gets what it opens.
- Setgid exec makes the process non-dumpable and sets `AT_SECURE` (`fs/exec.c`, `security/commoncap.c`): same-uid processes cannot ptrace it or reopen its fds, but can run the wrapper themselves.
- `uinput_open` has no capability check (`drivers/input/misc/uinput.c`); one virtual device per open file.
- LSMs (AppArmor, SELinux, Landlock, BPF LSM) and the device cgroup (`DeviceAllow=`) only restrict; none grants access DAC denies.

## Mechanisms

| Mechanism | Per program? | Same-uid bypass | Patch needed | Here |
|---|---|---|---|---|
| System unit `OpenFile=` / `ListenSpecial=` (PID 1 opens the node) | yes | only kill, if unit, binary and config are root-owned | `sd_listen_fds` or a preload shim | fits daemons, not GUI apps like Weylus |
| Dedicated uid (`DynamicUser=`) | yes | none (uid check fails for ptrace and /proc) | only if it needs session IPC | xremap already |
| Setgid wrapper | partly | anyone of the uid can run the wrapper | drop gid before spawning | possible |
| pkexec + per-uid ACL while running (current Weylus) | no, time-limited | any process of the uid during the run | no | current |
| AppArmor | yes, by path | only if the whole session is confined | no | not enabled |
| BPF LSM `file_open` keyed by a root-owned cgroup | yes | no | no | `bpf` LSM active; custom program |
| Mount-ns private node, Landlock, capabilities | no | `/proc/<pid>/root` (READ mode), CAP_DAC_OVERRIDE too broad | – | not useful |
| logind `TakeDevice`, seatd, inputfd | no | – | yes | one controller per session; seatd has no uinput; inputfd unmerged |
| RemoteDesktop/InputCapture portal + libei | yes (dialog) | persisted grants keyed by spoofable host app id | yes | niri has none (niri#390; PRs #1966, #4228 unmerged); no stylus device type |

Existing tools (ydotool, keyd, Weylus: a group; Steam, Sunshine, edgepad: `uaccess`; input-remapper: D-Bus policy open to all local users, inferred; kanata with `port`: any local TCP client; xremap IPC: `SO_PEERCRED` same uid) are all per uid or wider.

## niri (26.04, source at 531038d)

- `docs/wiki/Security-Model.md`: "Niri assumes that programs running unsandboxed on the host are **trusted**."
- `src/niri.rs`: `zwp_virtual_keyboard_v1` and `zwlr_virtual_pointer_v1` are offered to every client for which `client_is_unrestricted` holds, i.e. every client not connected through `wp_security_context_v1` (`src/handlers/mod.rs:504-507`). `wtype` works without any device access.
- `src/dbus/freedesktop_a11y.rs`: `org.freedesktop.a11y.KeyboardMonitor.WatchKeyboard` records the caller's unique name with no access check; afterwards every key event is sent to it as a `KeyEvent` signal (`released, state, keysym, unichar, keycode`), addressed to that name only (`set_destination`). The `dbus` feature is a default feature; nixpkgs' niri 26.04 binary contains the interface.
- `src/input/mod.rs` `on_keyboard` calls `a11y_process_key` with no `is_locked()` check before it, so by reading, watchers also get keys typed at the lock screen.
- Virtual-keyboard input does not take that path. niri only registers smithay's manager (`delegate_virtual_keyboard_manager!`, `src/handlers/mod.rs:283`); smithay 0.7.0 (`src/wayland/virtual_keyboard/virtual_keyboard_handle.rs`, `Request::Key`) sends each key straight to the focused surface's `wl_keyboard`. niri never sees these keys: no binds, no a11y `KeyEvent`, no IPC, no log. Virtual-pointer input is niri's own code (`src/protocols/virtual_pointer.rs`) and does go through `process_input_event` (`src/handlers/mod.rs:671-686`), also without IPC or logging of the client.
- Observed: the session bus lets a same-uid `dbus-monitor` (`BecomeMonitor`) see these unicast signals while another client watches.

## Consequence

Inside one uid on niri, device permissions do not separate programs: injection is open through Wayland, reading through D-Bus (observed). What device permissions still protect: other uids, sandboxed apps (Flatpak / security-context, no host D-Bus), and anything outside the niri session. Defence against untrusted code is sandboxing it, which niri's page also says.

## Test in a real session

Watcher (save as `/tmp/kbwatch.py`): calls `WatchKeyboard` as an ordinary client and prints received keys for N seconds.

```python
import sys, time
from jeepney import DBusAddress, new_method_call, HeaderFields, MessageType
from jeepney.io.blocking import open_dbus_connection

seconds = float(sys.argv[1])
conn = open_dbus_connection(bus="SESSION")
addr = DBusAddress("/org/freedesktop/a11y/Manager", bus_name="org.freedesktop.a11y.Manager",
                   interface="org.freedesktop.a11y.KeyboardMonitor")
reply = conn.send_and_get_reply(new_method_call(addr, "WatchKeyboard"))
print("WatchKeyboard reply:", reply.header.message_type.name, reply.body, flush=True)
end = time.time() + seconds
while time.time() < end:
    try:
        msg = conn.receive(timeout=max(0.1, end - time.time()))
    except TimeoutError:
        break
    if msg.header.message_type == MessageType.signal and msg.header.fields.get(HeaderFields.member) == "KeyEvent":
        released, state, keysym, unichar, keycode = msg.body
        if not released:
            print(f"KEY {chr(unichar) if unichar else hex(keysym)!r} keycode={keycode}", flush=True)
```

Run it with:

```sh
nix shell --impure --expr '(import (builtins.getFlake "nixpkgs") {}).python3.withPackages (p: [p.jeepney])' \
  -c python3 /tmp/kbwatch.py 20
```

Use throwaway text only; anything typed while it runs is printed.

1. Unlocked: start it, type `abc123` into another window within 20 s. Expected if the reading holds: `WatchKeyboard reply: method_return`, then `KEY 'a'` … `KEY '3'`. An `error` reply means the interface is absent or refused.
2. Lock screen: start it with `40`, lock the screen at once, type a dummy string such as `zzlock` at the lock prompt (not the password), press Escape, then **wait until the 40 s are over before unlocking**, so the real password is not captured. Expected by reading: `zzlock` appears.
3. Optional, eavesdropping: while step 1 runs, in a third terminal run `dbus-monitor --session "interface='org.freedesktop.a11y.KeyboardMonitor'"` and type; if `KeyEvent` lines appear there too, any same-uid monitor can read keys whenever some client watches.

### Result (cedrus, niri 26.04 from nixpkgs, 2026-12-04)

- Step 1: `WatchKeyboard` returned `method_return ()` to an ordinary client (no prompt, no error). During a 4 s run it received 4 `KeyEvent`s for a Ctrl+W typed on the physical keyboard: `(false, 16, 65507, 0, 37)`, `(false, 20, 119, 23, 25)`, `(true, 20, 65507, 0, 37)`, `(true, 16, 119, 119, 25)`, i.e. press/release, modifier state, keysym (Control_L, `w`), unichar and keycode.
- Step 3: a `dbus-monitor --session` started alongside saw the same 4 signals. Any same-uid process can therefore read keys either by calling `WatchKeyboard` or by monitoring while another client watches.
- A `Shift_L` tap injected with `wtype -k Shift_L` during the run did not produce a `KeyEvent`, as expected: smithay delivers virtual-keyboard keys directly to the focused client, bypassing niri's input handling (see "niri").
- Step 2 (lock screen) not run: it needs the owner at the keyboard.

Sources: kernel v6.18 (`kernel/ptrace.c`, `security/yama/yama_lsm.c`, `fs/proc/base.c`, `kernel/pid.c`, `fs/exec.c`, `kernel/cred.c`, `security/commoncap.c`, `fs/namei.c`, `drivers/input/misc/uinput.c`, `drivers/input/evdev.c`); man pages pidfd_getfd(2), ptrace(2), proc_pid_fd(5), unix(7), systemd.service(5) (`OpenFile=`), systemd.socket(5) (`ListenSpecial=`); org.freedesktop.login1(5); seatd 0.9.3 source; xdg-desktop-portal source (`xdp-session.c`, `xdp-session-persistence.c`, `xdp-app-info-host.c`); wayland-protocols MR !110 (inputfd); niri source and wiki; tool READMEs and nixpkgs modules (ydotool, input-remapper, kanata, keyd, xremap, weylus, steam-hardware, sunshine).
