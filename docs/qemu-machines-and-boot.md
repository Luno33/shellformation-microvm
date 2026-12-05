# QEMU Machines and Boot

The concepts behind running a virtual machine with QEMU: what a QEMU machine is, how emulated boards differ across architectures, and how a virtual machine boots.

## What a "machine" is

A QEMU **machine** (machine type, board model) is the emulated motherboard: the chipset, buses, memory map, fixed peripherals, and where firmware and the CPU reset vector live. `-machine <name>` picks which board QEMU emulates. The CPU (`-cpu`) is chosen separately: the machine is the board the CPU sits in. List them with `qemu-system-<arch> -machine help`.

## Two kinds of boards

QEMU emulates many boards per architecture, of two kinds:

- **Real-hardware models** reproduce a physical machine. On x86 the general-purpose ones model real Intel chipsets: `pc` (i440FX, 1996, PCI only) and `q35` (Q35/ICH9, 2009, adds PCI Express). On arm64 they are specific devices like `raspi3b` or `cubieboard`, useful only for emulating that exact device.
- **Invented-for-virtualization boards** have no physical counterpart. On arm64 this is `virt`, the general-purpose virtual board. On x86 it is `microvm`, a stripped minimal one.

The asymmetry between the two architectures:

- x86 has no purely virtual *general* board. A normal x86 VM runs on `q35`/`pc`, which model real chipsets and inherit their legacy (BIOS handoff, PCI host bridge, ACPI). `microvm` was invented to throw that out, with devices on virtio-mmio. It exists **only on x86_64**.
- arm64's general board `virt` is itself invented and already minimal (device tree, direct kernel boot, virtio), so no arm `microvm` is needed: strip `virt` and it already is a microVM. `virt` exists **only on arm64 (and RISC-V)**.

The microVM board is therefore `microvm` on x86_64 and a stripped `virt` on arm64.

## Versioned machine names (the "Ubuntu 22.04 PC" entries)

`-machine help` shows many entries like `pc-q35-jammy` ("Ubuntu 22.04 PC") and `pc-q35-8.2` ("Standard PC"). These are the **same board frozen at a specific hardware revision**, not different OSes:

- The year in the description (1996, 2009) is the **real Intel chipset** being modelled, not a version.
- Between releases QEMU changes default device versions, CPU features, and ACPI tables. Live migration and saved-state restore need byte-identical hardware on both ends, so each revision is frozen behind a versioned name. `pc-q35-8.2` keeps presenting 8.2 hardware even under a newer QEMU.
- Upstream versions by QEMU number (`-8.2`). Ubuntu adds codename aliases (`-jammy`, `-noble`, plus `-hpb` and `-maxcpus` variants) to pin hardware across a distro lifecycle. These appear only on x86 `pc`/`q35`. The arm `virt` board is versioned by QEMU number only.
- The guest OS is unrelated: any OS runs on any of these boards. The codename is a hardware-ABI tag.

Practical rule: **pin an explicit machine name** (e.g. `microvm`). Distros remap the bare `pc`/`q35` aliases and the default machine to their own revision (on a noble host the default is `pc-i440fx-noble-v2`).

## How virtio devices attach: virtio-pci vs virtio-mmio

A virtio device (virtio-net, virtio-blk) needs a **transport**: the mechanism by which the guest discovers the device and reaches its control registers. QEMU offers two.

**virtio-pci.** The device appears on an emulated Peripheral Component Interconnect (PCI) bus. The guest finds it by enumerating the bus, reading each slot's identity and where its registers are mapped. It supports rich features like Message Signalled Interrupts and device hotplug, but it needs the whole PCI host bridge, the legacy machinery microVMs want gone.

**virtio-mmio.** The device's registers sit at a fixed physical address with one interrupt, reached by ordinary memory reads and writes (Memory-Mapped Input Output). There is no bus to scan, so the guest must be told where each device lives. That comes from a device tree, from Advanced Configuration and Power Interface (ACPI) tables, or from the kernel command line (the `virtio_mmio.device=` entries QEMU can append for you).

Which transport each board uses:

- `microvm` has no PCI bus by default, so its devices use virtio-mmio. With ACPI on (its default) the guest discovers the mmio devices from ACPI tables and also gets a clean poweroff, so no manual command line entries are needed. The option `pcie=on` adds a PCI bus, the same kind the `virt` board has, and needs ACPI on. With that bus, devices can use virtio-pci instead, which sends interrupts straight to the CPU (see [interrupts.md](knowledge/interrupts.md)).
- `virt` and the PC boards have PCI, and virtio-pci is the native, preferred transport there.

In QEMU device names the suffix is the transport: `virtio-net-pci` carries its own PCI transport, while `virtio-net-device` is the bare device that binds to whatever virtio bus the board provides (virtio-mmio on `microvm`).

## Firmware boot vs direct kernel boot

The boot job is: get the kernel into memory and jump to it. Two ways.

**Firmware boot (the standard way physical machines boot).** Mimics real hardware as a relay: CPU starts in firmware (BIOS, or **UEFI** on modern systems) -> firmware initialises hardware and scans for disks -> loads a bootloader (GRUB) from disk -> bootloader finds kernel + initramfs on the disk filesystem -> jumps to the kernel. Right for real hardware that must discover unknown devices. It costs seconds and needs firmware ROM, a bootloader, and a bootable partitioned disk. UEFI is just the modern firmware doing the first stages. A VM can boot this way too, loading a UEFI blob (e.g. edk2) as its firmware.

**Direct kernel boot (the microVM way).** A VM has no unknown hardware to discover, so QEMU plays bootloader itself:

- `-kernel <vmlinuz>`: load the kernel straight into guest RAM.
- `-initrd <initramfs>`: optional small temporary root in RAM. Holds the drivers the kernel needs to reach the real root disk (e.g. virtio-blk), then hands off and is discarded. Skippable if those drivers are built into the kernel.
- `-append "<cmdline>"`: kernel command line, e.g. `root=/dev/vda1 console=ttyS0`.

The CPU then executes the kernel immediately: no firmware, no bootloader, boot in milliseconds. The real root filesystem is the disk named by `root=`, mounted directly instead of found by a bootloader. The initramfs is not it. Direct kernel boot is what gives microVMs their millisecond boot on both architectures. The dedicated x86 `microvm` board strips even more on top.

The initramfs lives in RAM only because the kernel has no disk access yet, not as a way to make the VM ephemeral. A guest can be built to run entirely from the initramfs with no root disk, but that is a separate filesystem choice, independent of how the kernel is booted.

## Guest clock without firmware

Skipping firmware also skips whoever used to set the clock. A guest gets wall-clock time from an emulated **real-time clock (RTC)** chip or a **paravirtual clock** (the host hands time over, for example `kvmclock` on x86), copied into system time by the kernel before userspace starts. That early step needs a source ready when it runs. On x86 the RTC driver is built in and `kvmclock` exists, so time is correct early. On arm64 `virt` the `PL031` RTC holds correct time but the generic kernel ships its driver as a loadable module that loads too late, and arm64 has no paravirtual clock. So the guest runs early boot at the epoch (1 January 1970) until **Network Time Protocol (NTP)** sync corrects it seconds later.

Firmware boot hides this (the longer path leaves time for NTP), direct kernel boot does not. Anything needing correct time at first boot, a Transport Layer Security (TLS) handshake or signed package metadata, fails in that window. One fix that works on every boot: the host passes the current time on the kernel command line, and a `systemd-timesyncd` drop-in sets the clock from it before NTP starts.

## CPU clock rate without KVM

Every x86 CPU has a counter that goes up at a steady rate, billions of times per second. It is called the **Time Stamp Counter (TSC)**. Linux measures time with it: ticks passed, divided by the rate, gives seconds passed. But Linux does not know the rate in advance. At boot it finds it in one of two ways:

- **Ask the hypervisor.** With KVM, the hypervisor simply tells the guest the rate, through a channel called `kvmclock` ([source](https://github.com/torvalds/linux/blob/v6.8/arch/x86/kernel/kvmclock.c#L323-L324)).
- **Measure it.** Linux waits a known amount of time on a separate timer chip with a known speed, and counts how many ticks passed. A PC has three such chips. Linux reads the oldest one through the PC speaker ([source](https://github.com/torvalds/linux/blob/v6.8/arch/x86/kernel/tsc.c#L446-L462)). The other two are newer timers that standard PCs also have ([source](https://github.com/torvalds/linux/blob/v6.8/arch/x86/kernel/tsc.c#L750-L760)).

If both fail, Linux logs `Marking TSC unstable due to could not calculate TSC khz` ([source](https://github.com/torvalds/linux/blob/v6.8/arch/x86/kernel/tsc.c#L1591)) and falls back to a much coarser clock. The guest then boots very slowly.

A guest can get neither. QEMU's `microvm` board under macOS's hypervisor on Intel Macs (Hypervisor Framework) is one such case:

- **Nobody tells the rate.** Hypervisor Framework has no `kvmclock`. QEMU can pass the rate the way VMware does, but Linux trusts that only on real VMware ([source](https://github.com/torvalds/linux/blob/v6.8/arch/x86/kernel/cpu/vmware.c#L457)).
- **Nothing to measure against.** `microvm` drops most PC hardware to stay small. It keeps the oldest timer chip ([source](https://github.com/qemu/qemu/blob/2d3df8abca265c9bcc9e438d691d561592060998/hw/i386/microvm.c#L262-L268)), but not the PC speaker Linux reads it through ([source](https://github.com/qemu/qemu/blob/2d3df8abca265c9bcc9e438d691d561592060998/hw/audio/pcspk.c#L226)). The two newer timers are missing too ([source](https://github.com/qemu/qemu/blob/2d3df8abca265c9bcc9e438d691d561592060998/hw/i386/acpi-microvm.c#L159)).

In that case the host can tell the guest the rate itself, on the kernel command line, as `tsc_early_khz=<rate in kHz>` ([source](https://github.com/torvalds/linux/blob/v6.8/arch/x86/kernel/tsc.c#L1508-L1509)). On an Intel Mac, `sysctl -n machdep.tsc.frequency` gives the rate in Hz ([source](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/dev/i386/sysctl.c#L839)). QEMU itself uses that same value as the guest's rate ([source](https://github.com/qemu/qemu/blob/2d3df8abca265c9bcc9e438d691d561592060998/target/i386/hvf/hvf.c#L175-L189)).

## How QEMU runs on the host: privilege and the two boundaries

QEMU is an ordinary userspace program, no root needed. The two things that look privileged are not, in a microVM:

- **Reaching the hypervisor.** On Linux QEMU opens `/dev/kvm`, granted by `kvm` group membership, not root. On macOS the Hypervisor Framework is a userspace API gated by a code-signing entitlement.
- **Networking.** Usermode networking ("SLIRP") is pure userspace and needs nothing. Only bridged or TAP networking needs privilege (`CAP_NET_ADMIN`, via the setuid `qemu-bridge-helper`), which a microVM avoids. Hence no password prompt. SLIRP also gives every guest the same fixed alias for the host, `10.0.2.2`. It is not the host's real network address, just a constant SLIRP defines, so a guest config can reference "the host" portably: a service listening on the host is reachable at `10.0.2.2:<port>` from inside the guest.

A guest sits behind **two boundaries**:

- **Guest to virtual machine monitor**, the hardware virtualization boundary (see [hardware-virtualization.md](knowledge/hardware-virtualization.md)). The guest physically cannot reach host memory or devices. This is the cage, identical on Linux Kernel-based Virtual Machine and macOS Hypervisor Framework.
- **Virtual machine monitor to host.** QEMU is still an ordinary process. A device-emulation escape lands here, with whatever QEMU can reach. A seccomp (secure computing) filter narrows what it may ask of the host kernel.

Boundary one is the isolation guarantee. Boundary two is defense in depth. Only boundary two differs by platform: seccomp is Linux-only, while macOS already confines the Hypervisor Framework process. The cage rests on boundary one, so the cross-platform guarantee holds.

### What the seccomp filter blocks

Seccomp is the Linux kernel facility that restricts which system calls a process may make. QEMU installs one on itself, exposed as four independent controls, each denying a class of syscalls. Strict denies all four (bare `-sandbox on` denies only `obsolete`). A feature needing the blocked integration relaxes its matching control, not the whole sandbox:

| Control (deny) | Blocks | Relax it for |
|---|---|---|
| `obsolete` | old, superseded syscalls | nothing in normal use |
| `spawn` | `fork`, `exec` | host-helper launches (bridge helper, builtin SMB, ifup/down scripts, exec migration) and `-daemonize` (QEMU forks to background itself) |
| `elevateprivileges` | `set*uid`/`set*gid`, sets no-new-privileges | dropping to another user mid-process |
| `resourcecontrol` | CPU affinity, scheduler priority | pinning virtual CPUs, setting guest priority |

A microVM with usermode networking, unpinned virtual CPUs and 9p sharing needs none relaxed: the first two sidestep `spawn` and `resourcecontrol`, and 9p sharing is in-process (no fork). The one trap is `-daemonize`, whose fork runs after the filter installs and is killed, so background QEMU from the shell instead. The filter installs once at startup, fail-closed: a host that cannot install it gets a QEMU that exits rather than runs unprotected.

## How the host shares files in: 9p vs virtiofs

A share lets the guest read and write a host directory. QEMU offers two mechanisms, differing in where the file server runs.

**9p (Plan 9 filesystem protocol).** The server is inside QEMU. The guest mounts a virtio-9p device and QEMU answers each request against the host directory. No extra process, no extra host binary, and it runs wherever QEMU runs, macOS included.

**virtiofs.** The server is a separate host daemon, `virtiofsd`, reached over the vhost-user protocol. It is faster, but costs two things. It is a second host binary, so no longer "QEMU only". And because that daemon must reach the guest's requests, QEMU backs all guest RAM as shared memory the daemon can map, widening boundary two above: a separate host process now holds the whole guest's memory.

virtiofs is a performance add-on. A self-contained runner wanting one trusted dependency and a narrow host boundary stays on 9p: no second daemon, no process mapping guest RAM, identical on Linux and macOS. virtiofsd is Linux-centric anyway (it leans on `memfd` and similar), so macOS is not an option there today.

Setting up a share takes two QEMU pieces. `-fsdev` is the host side: which folder to expose and how. `-device` is the guest side: it attaches that folder to the guest over a specific transport. The device name says how the folder is attached: `virtio-9p-pci` if the board has a PCI bus, `virtio-9p-device` if it does not.

### File ownership in a share

QEMU serves the share as an ordinary host process. Every file operation of the guest, root's included, runs on the host as the user running QEMU. Permissions are checked twice: the guest kernel checks against the owner QEMU reports, then the host checks QEMU's real system call. Only the host check is a boundary. QEMU running as root therefore gives the guest root's power over the share.

`-fsdev`'s `security_model` decides what QEMU stores and reports ([manpage](https://www.qemu.org/docs/master/system/qemu-manpage.html), `-fsdev`):

- `passthrough`: guest owners become real host owners. Needs QEMU running as root.
- `none`: passthrough without root. Modes, symlinks and new files are real host operations, and the guest sees the real host owner. A guest `chown` runs for real and fails ([source](https://github.com/qemu/qemu/blob/v10.0.2/hw/9pfs/9p-local.c#L1054-L1058)). Only the `chown` QEMU attempts on file creation has its failure ignored ([source](https://github.com/qemu/qemu/blob/v10.0.2/hw/9pfs/9p-local.c#L443-L455)).
- `mapped-xattr`: the guest's owner, mode and symlink target are stored in `user.virtfs.*` extended attributes, the real file keeps QEMU's user. New files land on the host as `0600` ([source](https://github.com/qemu/qemu/blob/v10.0.2/fsdev/file-op-9p.h#L30)), symlinks as regular files holding the target ([source](https://github.com/qemu/qemu/blob/v10.0.2/hw/9pfs/9p-local.c#L897-L909)).

## The serial console differs by architecture

A microVM has no screen, so the kernel prints boot messages and the shell to a serial port. `console=` in the kernel command line names that port, and the name differs by board: `console=ttyS0` on x86, `console=ttyAMA0` on the arm64 `virt` board. Name the wrong one and the screen stays blank even though the guest booted.
