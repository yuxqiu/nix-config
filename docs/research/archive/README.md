# Historical VM experiment evidence

The Cloud Hypervisor notes and measurements describe the experiment ended on 2026-12-20.
Its production implementation was saved in commit `fc749b4` and subsequently
removed at the owner's request. The research files were untracked at that
point, so the results are preserved here rather than discarded.

Commands in the historical handoff/results are obsolete. Current QEMU
checks use `../vm-run-checks.nix`; see [the runbook](../../RUNBOOK.md).
No runnable alternative-backend implementation is kept in this archive.

The [shared-libvirt design](vm-run-shared-libvirt-design.md) is historical too:
the owner subsequently rejected trusting a management daemon. Current direction
and migration status are in [the microvm.nix design](../vm-run-management-design.md).

- [KVM results](vm-run-kvm-results.md)
- [Local network measurements](vm-run-network-perf.md)
- [Measured samples](vm-run-network-measurements.json)
- [Checked summary](vm-run-network-summary.json)
- [Separate CPU profile](vm-run-network-profile.json)


The private-libvirt compatibility checkpoint, direct-QEMU validation and initial
shared-libvirt migration patch also live here after adoption. They describe
intermediate implementations; their commands and patch are historical. The
current implementation is modules/virtualization/vm-run, with the unified
research/vm-run-checks.nix builder and check-vm-run-integrated.py fixture. Obsolete
private-daemon and direct-runner fixture implementations were removed.
