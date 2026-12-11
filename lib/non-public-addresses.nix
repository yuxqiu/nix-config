# Address ranges no public host has: every entry of the IANA IPv4 and IPv6
# Special-Purpose Address Registries (RFC 6890) whose "Globally Reachable" is
# False, without the entries inside another one listed here, plus the
# multicast ranges. Smaller entries marked True inside these ranges (anycast
# services such as 192.0.0.9/32 or 2001:1::1/128) are left in: nothing that
# reads this list talks to them.
#
# vm-run rejects these destinations, except the benchmarking range, in its
# network namespace; os-install refuses an install target in them.
{
  ipv4 = [
    "0.0.0.0/8" # "This network"
    "10.0.0.0/8" # Private-Use (RFC 1918)
    "100.64.0.0/10" # Shared Address Space (RFC 6598), which covers Tailscale
    "127.0.0.0/8" # Loopback
    "169.254.0.0/16" # Link Local
    "172.16.0.0/12" # Private-Use (RFC 1918)
    "192.0.0.0/24" # IETF Protocol Assignments
    "192.0.2.0/24" # Documentation (TEST-NET-1)
    "192.88.99.2/32" # 6a44-relay anycast
    "192.168.0.0/16" # Private-Use (RFC 1918)
    "198.18.0.0/15" # Benchmarking
    "198.51.100.0/24" # Documentation (TEST-NET-2)
    "203.0.113.0/24" # Documentation (TEST-NET-3)
    "224.0.0.0/4" # Multicast (RFC 5771)
    "240.0.0.0/4" # Reserved, with Limited Broadcast 255.255.255.255/32
  ];
  ipv6 = [
    "::1/128" # Loopback
    "::/128" # Unspecified
    "::ffff:0:0/96" # IPv4-mapped
    "64:ff9b:1::/48" # Local-use IPv4-IPv6 translation
    "100::/64" # Discard-Only
    "100:0:0:1::/64" # Dummy prefix
    "2001::/23" # IETF Protocol Assignments
    "2001:db8::/32" # Documentation
    "3fff::/20" # Documentation
    "5f00::/16" # Segment Routing (SRv6) SIDs
    "fc00::/7" # Unique-Local, which covers Tailscale's fd7a:115c:a1e0::/48
    "fe80::/10" # Link-Local Unicast
    "ff00::/8" # Multicast (RFC 4291)
  ];
}
