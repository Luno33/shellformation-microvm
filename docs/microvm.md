# MicroVMs

## What is a MicroVM

MicroVM is an architecture pattern: configure a virtual machine with a small set of devices for a particular workload, omitting much of the hardware found in a general-purpose PC. The exact device set and boot path depend on the VMM and machine type.

The isolation is identical to a full VM. The guest still gets its own kernel, separated by the hardware hypervisor (see [hardware-virtualization.md](knowledge/hardware-virtualization.md)). The guest just doesn't get a simulated 1990s PC to boot on.

### Direct Kernel Boot

Direct kernel boot is one way to start Linux in a microVM. QEMU can load the kernel into guest memory and start it without the usual firmware-and-bootloader path. This is not inherent to microVMs: QEMU documents `qboot` as the default BIOS for its x86 `microvm` machine. See [virtual machine boot](knowledge/virtual-machine-boot.md) for the distinction.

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

This project runs the microvm board on x86_64 and the equivalent virt board on arm64, since microvm exists only on x86_64 (see [QEMU machine models](knowledge/qemu-machine-models.md)).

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
