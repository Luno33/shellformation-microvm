# The Guest

The guest is what runs inside the virtual machine. This doc explains how it is shaped and why, so the rest of the project makes sense.

## Three layers: kernel, init, root filesystem

A guest is three independent pieces.

- **Kernel.** We boot it directly into guest memory (`-kernel`, no firmware, see [qemu-machines-and-boot.md](qemu-machines-and-boot.md)).
- **Root filesystem.** Everything under `/`: the shell, libraries, `/etc`, the package manager, the services, the installed tools. The whole userland. The kernel mounts it as `/` after boot.
- **Init system.** The first process the kernel starts, which brings up the services that make the guest usable.

Kernel and root filesystem are independent. That is why we can pair Ubuntu's published kernel with Ubuntu's cloud root filesystem with no extraction step. It is also why a different kernel or a different userland can be swapped in without rebuilding the other.

## Provisioning

The guest is configured on its first boot. The Ubuntu image ships cloud-init, a program that runs once on first boot and applies a configuration: create the user, install the Secure Shell (SSH) key, install packages, set up mounts. The configuration is built when the image is created, and the guest fetches it from a **datasource**.

We use the cloud-init **NoCloud** datasource. The only question is how NoCloud is handed the location of the configuration. It accepts three ways.

1. **System Management Basic Input Output System (SMBIOS) serial number.** The firmware exposes descriptive tables about the machine. The seed Uniform Resource Locator (URL) is smuggled into the serial number field, and the guest reads it back through the Desktop Management Interface (DMI). This needs firmware to build the tables.
2. **Kernel command line.** The seed URL is passed as `ds=nocloud-net;s=<url>`, and the guest reads it from its own kernel command line. No firmware needed.
3. **CIDATA disk.** A small disk or image labelled `CIDATA` holding the configuration files. Creating that image needs an extra host tool.

We use the **kernel command line** (option 2). The leanest board on x86_64, `microvm`, has no SMBIOS, so option 1 does not work there (see [qemu-machines-and-boot.md](qemu-machines-and-boot.md)). Option 3 would add a host tool to build the labelled image, against the goal of keeping the host to QEMU only. The kernel command line needs neither, so it is the smallest path that works on every board.

All of this happens once, at build. The image is provisioned a single time and then reused, so what reaches later boots is only what a reboot does not erase. Anything written to the filesystem survives: a created user, an installed package, a masked service (a symlink on disk). It bakes into the image and never needs redoing. A runtime action survives nothing: setting the clock changes a live value that the next reboot resets, so to stay true it has to be reapplied on every boot.

That is the split between cloud-init's two command hooks. **runcmd** runs late and once, which fits state that bakes in. **bootcmd** runs early and on every boot, which fits actions a reboot undoes, like correcting the clock on a firmware-less boot (see [qemu-machines-and-boot.md](qemu-machines-and-boot.md)).

## Which kernel, and why we do not shrink it

Ubuntu's only practical kernel is `generic`. Older Ubuntu shipped distinct `kvm` and `virtual` kernel flavours tuned for virtual machines, but on current releases both are now empty metapackages that resolve to the `generic` kernel binary. The other optimized kernels Canonical maintains (`aws`, `azure`, `gcp`, `raspi`, and similar) are tied to specific hardware or cloud hypervisors, not general local virtual machines.

So there is no lighter Canonical kernel to adopt for an Ubuntu guest. The `generic` kernel is the kernel, on every architecture. Shrinking the kernel would mean building or sourcing one ourselves, which the project does not do.

## Complete base versus lean base

There are two ways to compose a guest, and they trade against each other.

- **Complete.** A full distribution like Ubuntu: the `glibc` C library, systemd, snap, the whole package ecosystem. Large and slower to boot, but it runs almost anything unmodified. This is what most workloads expect.
- **Lean.** A minimal distribution like Alpine: the `musl` C library, a small init like OpenRC, and a genuinely distinct virtual-machine kernel. Small and fast, but `musl` differs from `glibc` enough that prebuilt binaries and some runtimes break on it.

The project favors the complete base, because the priority is that a workload just runs. The lean base is the alternative for users who accept the compatibility cost in exchange for size and speed.

## Boot readiness

What makes a guest "ready" is not every service finishing, it is a specific **critical chain** of services reaching the thing you wait for, in our case SSH. Most services start in parallel, off that chain, and never delay readiness. SSH in particular is ordered after the network being configured, not after the network being declared fully online, so the slow "wait for network online" step does not gate it.

This matters when reading boot timings. `systemd-analyze blame` lists how long each service took, but it counts time spent running in parallel, so it overstates. `systemd-analyze critical-chain` shows what actually sits on the path to readiness. Trimming services that are not on the critical chain does not make the guest ready any sooner.

## Guest attack surface

The guest has its own attack surface, separate from QEMU's (which is covered host-side in the architecture). Two facts shape it.

First, almost nothing faces the network. In a typical boot the only service listening on a network port is SSH. The name resolver listens only on localhost. So the remotely reachable surface is essentially one port.

Second, the rest of the surface is **local**: system daemons reaching the message bus or holding privileged sockets. This matters after a compromise, as escalation targets, not as a way in. Reducing it follows one line:

- A daemon that manages **hardware or a feature the guest does not have** (a modem, a multipath storage fabric) is safe to remove. No workload can use what is not there.
- A daemon that provides a **capability a workload might use** (installing packages, mediating privilege, managing disks) is not safe to remove on a complete base. Removing it can break a workload that relied on it.

Removal means **masking** the service: its unit is pointed at nothing, so it can never start, not even when another service tries to pull it in as a dependency. That is stronger than disabling, which only stops automatic start and still allows a dependency to launch it.

So on a complete base, only the first kind is masked. Deeper reduction is the job of the lean base, where the small surface comes for free.
