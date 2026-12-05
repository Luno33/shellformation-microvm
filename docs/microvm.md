# MicroVMs

## What is a MicroVM

MicroVM is an architecture pattern: take a traditional virtual machine and strip it down to the minimum needed to boot a Linux kernel. Remove the BIOS/UEFI firmware, PCI (Peripheral Component Interconnect) bus emulation, USB, display, ACPI (Advanced Configuration and Power Interface) tables, and all legacy hardware emulation. What remains is a tiny VMM (Virtual Machine Monitor) that boots a kernel in milliseconds instead of seconds, using a fraction of the memory.

The isolation is identical to a full VM. The guest still gets its own kernel, separated by the hardware hypervisor (see [hardware-virtualization.md](knowledge/hardware-virtualization.md)). The guest just doesn't get a simulated 1990s PC to boot on.

### Direct Kernel Boot

Firmware exists to initialize physical hardware and find a bootable disk. A VM has no physical hardware, so microVMs skip it entirely: the VMM loads the kernel straight into guest memory and starts execution. No firmware, no bootloader. This is why they boot in milliseconds instead of seconds.

## VMM Comparison

VMM overhead is the memory the VMM process itself consumes on the host, excluding guest RAM. 9p (Plan 9 Filesystem Protocol) and virtiofs are protocols for sharing host directories with the guest. 9p sends each file operation as a network message to the host. virtiofs uses shared memory between host and guest, avoiding the per-operation round trip. virtiofs is the modern replacement.

| Viable | Runtime | VMM overhead | Boot time | 9p | virtiofs | Language | Linux | macOS |
|---|---|---|---|---|---|---|---|---|
| | Docker container | 10-20 MB | Tens of ms (no kernel boot) | n/a | n/a | Go | Yes | Yes (via VM) |
| ❌ | Firecracker | <= 5 MB | <= 125 ms | **No** | **No** | Rust | Yes | No |
| ❌ | Cloud Hypervisor | ~30 MB | < 100 ms | No | **Yes** | Rust | Yes | No |
| ✅ | libkrun | Single-digit MB | Sub-second | No | **Yes** | Rust | Yes | **Yes** (Hypervisor.framework) |
| ❌ | crosvm | No published number | No published number | Yes | **Yes** | Rust | Yes | Partial |
| ✅ | QEMU microvm (current) | ~15-30 MB | ~300-400 ms | Yes | Limited documentation | C | Yes | Yes (HVF) |
| ✅ | Full QEMU | ~150 MB | ~5 seconds | Yes | Yes | C | Yes | Yes (HVF) |

This project runs the microvm board on x86_64 and the equivalent virt board on arm64, since microvm exists only on x86_64 (see [qemu-machines-and-boot.md](qemu-machines-and-boot.md)).

**Firecracker is ruled out.** No filesystem sharing by design.

### Minimum Guest RAM

Firecracker enforces a minimum of 128 MB. A stripped-down Linux with BusyBox (a single ~2 MB binary that replaces hundreds of standard Linux tools like ls, cp, sh, grep) can boot in 64 MB on QEMU or Cloud Hypervisor. The current shellformation uses 2 GB because it runs a full Ubuntu.

## CPU and RAM Allocation

vCPUs (virtual CPUs) are just host threads, fully overcommittable. A machine with 8 threads can run 50 VMs with 2 vCPUs each. They contend only when all are active at once. **CPU is not the density bottleneck. RAM is.**

Guest RAM is allocated upfront by default. Two techniques reduce this:

- **Memory ballooning (virtio-balloon):** the host asks the guest to return unused memory pages. Cooperative: the guest kernel participates.
- **Demand paging (lazy allocation):** host RAM pages are only allocated when the guest writes to them. Transparent to the guest, requires host-side configuration.

## Density

On a machine with 32 GB RAM and 8 cores, using 128 MB guest RAM per instance:

- **Firecracker**: ~240 instances (5 MB VMM + 128 MB guest = ~133 MB each). Creation rate: 150 microVMs/second.
- **Full QEMU**: far fewer in practice due to 150 MB VMM overhead and higher minimum guest RAM.
- **Containers**: thousands, since there is no guest kernel and no VMM overhead.

MicroVMs close the density gap with containers significantly, while keeping hardware-level isolation.

## Candidate VMMs

| VMM | Pros | Cons |
|---|---|---|
| **QEMU microvm** | Battle-tested, same QEMU binary, 9p works, minimal migration effort | Still carries the full QEMU C codebase (~2M lines), larger attack surface |
| **libkrun** | Rust, native virtiofs, library (embeddable), used by NVIDIA OpenShell, native macOS support | Younger project, no published overhead numbers found |
