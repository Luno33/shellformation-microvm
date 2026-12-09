# systemd Boot and Unit Dependencies

systemd starts services and mounts as **units**, using dependencies to decide which units start and in what order.

## Units and startup order

A **unit** is something systemd can start or manage, such as a service, mount, or target. A **target** groups units and provides a named synchronization point during boot.

`Wants=` and `Requires=` pull other units into the startup transaction. `After=` only orders units that are already in the transaction. For example, `After=network.target` does not itself start `network.target`. Units without ordering dependencies can start in parallel.

## Finding what delays a boot

The boot path that matters is the ordered set of units leading to the target or service whose availability you need. `systemd-analyze critical-chain` prints the time-critical chain for the default target or a named unit. It shows which ordered units lie on that path.

`systemd-analyze blame` lists units by time spent activating. A unit can spend time waiting for another unit, and many units start in parallel. So a long time in `blame` does not by itself mean that the unit delays the target you care about. Use `critical-chain` to see whether it is on that path.

## Filesystem mounts and boot

`/etc/fstab` is the system file that lists filesystems to mount. systemd converts its entries into mount units.

If a mount depends on networking, the `_netdev` option tells systemd to treat it as a network mount. systemd orders network mounts after `network-online.target`, a boot-time synchronization point for a sufficiently configured network. The network manager determines what “online” means.

The `nofail` option tells systemd not to wait for the mount before continuing boot. The mount is still attempted, and it may still fail.

## Disabling and masking units

Disabling a unit removes the links that would start it automatically through systemd's enablement relationships. A disabled unit can still be started manually or by another unit.

Masking a unit links its unit name to `/dev/null`. systemd cannot activate a masked unit, either manually or as a dependency. Masking is stronger than disabling.

## Sources

systemd 262 documentation (read 2026-12-07):

- Units, targets, and the difference between requirement and ordering dependencies: [systemd.unit](https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html) and [systemd.target](https://www.freedesktop.org/software/systemd/man/latest/systemd.target.html).
- `systemd-analyze blame` reports activation times and warns that waits and parallel startup can make the output misleading. `critical-chain` prints the time-critical chain for a selected unit or the default target: [systemd-analyze](https://www.freedesktop.org/software/systemd/man/latest/systemd-analyze.html).
- fstab entries become mount units. `_netdev` makes a mount a network mount, and `nofail` means boot continues without waiting for it: [systemd.mount](https://www.freedesktop.org/software/systemd/man/latest/systemd.mount.html). `network-online.target` is a boot-time synchronization point whose meaning depends on the network manager: [systemd.special](https://www.freedesktop.org/software/systemd/man/latest/systemd.special.html#network-online.target).
- `disable` removes enablement links. `mask` links a unit to `/dev/null` and prevents activation: [systemctl](https://www.freedesktop.org/software/systemd/man/latest/systemctl.html).

Linux man-pages util-linux 2.43.devel-739-eee2e (read 2026-12-09):

- `/etc/fstab` contains descriptive information about filesystems the system can mount: [`fstab(5)`](https://man7.org/linux/man-pages/man5/fstab.5.html).
