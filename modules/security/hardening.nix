{
  flake.modules.nixos.hardening =
    { lib, pkgs, ... }:
    let
      # Network protocols nothing here uses. Opening a socket of an unloaded
      # family autoloads its module (request_module("net-pf-%d"),
      # net/socket.c), and unprivileged user namespaces make these reachable
      # from any process. `install … false` refuses the module itself, so
      # modules that depend on it (kafs, can-raw, sctp_diag, …) cannot load
      # either. NixOS's Ubuntu blacklist (/etc/modprobe.d/ubuntu.conf)
      # already turns off autoload for ax25, netrom, x25, rose, rds and
      # af_802154, so they are not repeated here.
      unusedNetworkProtocols = [
        "af_key" # PF_KEY (IPsec key management)
        "appletalk"
        "atm"
        "can"
        "l2tp_core"
        "phonet"
        "rxrpc"
        "sctp"
        "tipc"
      ];
    in
    {
      boot.extraModprobeConfig = lib.concatMapStrings (
        module: "install ${module} ${pkgs.coreutils}/bin/false\n"
      ) unusedNetworkProtocols;

      # Boot parameters that make kernel exploits less predictable.
      # Semantics and costs from the kernel's
      # Documentation/admin-guide/kernel-parameters.txt, mm/Kconfig and
      # security/Kconfig.hardening (6.18).
      boot.kernelParams = [
        # Writes through /proc/<pid>/mem may override page protections (patch
        # read-only code) only for an active ptracer; NixOS kernels default to
        # always (PROC_MEM_ALWAYS_FORCE=y).
        "proc_mem.force_override=ptrace"
        # Keep each slab cache separate (NixOS kernels merge them:
        # SLAB_MERGE_DEFAULT=y), so a heap overflow stays within one cache.
        "slab_nomerge"
        # Randomise the page allocator's free lists. Compiled in
        # (SHUFFLE_PAGE_ALLOCATOR=y) but off unless this parameter is set.
        "page_alloc.shuffle=1"
        # Zero pages and slab objects when freed (init_on_alloc is already on
        # by default). Kconfig.hardening: "Most cases see 3-5% impact".
        "init_on_free=1"
      ];

      boot.kernel.sysctl = {
        # ── Kernel pointer leaks ──
        "kernel.kptr_restrict" = 2; # Hide kernel pointers (NixOS default is 1)
        "kernel.dmesg_restrict" = 1; # Restrict dmesg to CAP_SYSLOG (also the default of NixOS's kernels, which set SECURITY_DMESG_RESTRICT)

        # ── BPF hardening ──
        "net.core.bpf_jit_harden" = 2; # Full BPF JIT hardening
        "kernel.unprivileged_bpf_disabled" = 1; # No unprivileged BPF, and root cannot turn it back on (the default with BPF_UNPRIV_DEFAULT_OFF=y is 2, which root can change)

        # ── TTY / LDISC ──
        "dev.tty.ldisc_autoload" = 0; # Prevent line discipline autoload

        # ── Filesystem hardening ──
        # systemd's sysctl.d/50-default.conf sets protected_fifos/regular to 1
        # (refuse O_CREAT on another user's FIFO/file in world-writable sticky
        # directories); 2 extends that to group-writable sticky directories.
        "fs.protected_fifos" = 2;
        "fs.protected_regular" = 2;
        # No core dumps from SUID programs (systemd's sysctl.d/50-coredump.conf sets 2)
        "fs.suid_dumpable" = 0;

        # ── ASLR ──
        "kernel.randomize_va_space" = 2; # Full ASLR, incl. brk (also the kernel default without CONFIG_COMPAT_BRK)

        # ── SysRq (debug shortcut) ──
        "kernel.sysrq" = 0; # Disable SysRq key

        # ── Ptrace ──
        "kernel.yama.ptrace_scope" = 1; # Restrict ptrace to descendants (also Yama's default, YAMA_SCOPE_RELATIONAL)

        # ── Network: redirects ──
        "net.ipv4.conf.all.send_redirects" = 0;
        "net.ipv4.conf.default.send_redirects" = 0;
        # The kernel default (1) lets any host on the link reroute our traffic
        # with ICMP redirects. Without forwarding, an interface accepts them if
        # either `all` or its own value is set (IN_DEV_RX_REDIRECTS,
        # include/linux/inetdevice.h), so the glob also covers interfaces that
        # exist before sysctl runs; systemd's udev rule re-applies matching
        # globs to each interface as it appears (99-systemd.rules).
        "net.ipv4.conf.*.accept_redirects" = 0;
        "net.ipv4.conf.*.secure_redirects" = 0;
        # IPv6 checks only the receiving interface's own value
        # (rt6_do_redirect, net/ipv6/route.c), and writing `all` does not
        # change existing interfaces, so the glob is needed here as well.
        "net.ipv6.conf.*.accept_redirects" = 0;
      };
    };
}
