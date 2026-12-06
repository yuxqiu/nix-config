{
  flake.modules.nixos.dracaena = {
    # Loads BBR at boot rather than relying on the sysctl write to autoload it.
    boot.kernelModules = [ "tcp_bbr" ];

    boot.kernel.sysctl = {
      # BBR (Cardwell et al., ACM Queue 14(5), 2016); cubic is the kernel
      # default. BBR paces best with fq; without it TCP paces with one
      # hrtimer per socket (net/ipv4/tcp_bbr.c).
      "net.core.default_qdisc" = "fq";
      "net.ipv4.tcp_congestion_control" = "bbr";

      # Packetization-layer PMTUD (RFC 4821), only once an ICMP black hole
      # is detected (ip-sysctl.rst tcp_mtu_probing): clients reach this
      # host through tunnels that can drop ICMP.
      "net.ipv4.tcp_mtu_probing" = 1;
    };
  };
}
