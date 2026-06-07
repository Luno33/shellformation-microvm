# Hardware Virtualization and Virtual Machine Isolation

## What is KVM

KVM is a Linux kernel module that turns the Linux kernel into a hypervisor. It is the bridge between the CPU's hardware virtualization features (see below) and the user space programs that want to create and run VMs. It exposes its interface at `/dev/kvm`. KVM is part of the Linux kernel since 2007, maintained by the kernel community, and is the foundation of most Linux-based virtualization (from cloud providers to local development VMs).

On macOS, the equivalent is Apple Hypervisor Framework (`Hypervisor.framework`).

## Kernel Space vs User Space

Linux splits execution into two worlds:

- **Kernel space**: the privileged core of the OS. It has unrestricted access to hardware, memory, and every process. The kernel, device drivers, and KVM live here. A crash here takes down the whole machine.
- **User space**: everything else. Applications, shells, browsers. Code here runs with restricted privileges and can only access hardware by asking the kernel (via system calls). A crash here only kills that process.

KVM is a kernel module (kernel space). The programs that manage VMs run in user space.

## CPU Hardware Isolation

Modern CPUs have hardware virtualization extensions that create two execution modes in the silicon:

- **Host mode**: where the normal OS runs
- **Guest mode**: a hardware-enforced jail

Each vendor implements this differently, but the isolation guarantees are equivalent:

| Vendor | Extension | Host/Guest separation | Page table isolation |
|---|---|---|---|
| Intel | VT-x (Virtualization Technology) | VMX (Virtual Machine Extensions) root / non-root | EPT (Extended Page Tables) |
| AMD | AMD-V (AMD Virtualization) | VMX root / non-root | NPT (Nested Page Tables) |
| ARM (Apple Silicon) | EL2 (Exception Level 2, ARMv8-A) | EL2 / EL1 | Stage-2 translation |

The OS exposes these hardware features through a hypervisor interface:

- **Linux**: KVM (kernel module, accessed via `/dev/kvm`)
- **macOS**: Apple Hypervisor Framework (userspace API, `Hypervisor.framework`)

When the hypervisor puts a CPU core into guest mode, the code running there **physically cannot**:

- Access host memory. The CPU enforces separate page tables per guest.
- Execute privileged instructions that affect the host. They cause a trap back to host mode.
- See host devices, processes, or filesystems.

This is not software isolation like containers (where the kernel hides things with namespaces but the guest shares the same kernel). The **CPU itself** refuses to let the guest touch anything outside its assigned memory and virtual devices.

### Same Architecture Only

Virtualization runs only guests of the host CPU's architecture. Apple Silicon runs ARM64 guests; x86 guests need emulation (QEMU TCG) or translation (Rosetta 2), both much slower. So on Apple Silicon every fast guest is ARM64, whatever the VMM.

### Nested Virtualization

Running a hypervisor inside a guest needs explicit hardware support. On Apple Silicon it exists only on M3 and later; M1 and M2 cannot. So a VMM on the host (one layer) works on any M-chip, but a VMM inside another VM (such as Podman's krun runtime inside the macOS podman machine) needs M3+. Container nesting is unrelated and runs on any M-chip: a container engine inside a guest (Docker inside the VM, or Docker-in-Docker) shares the guest kernel and starts no second hypervisor, so it adds no nesting requirement. Only a hypervisor inside a guest needs M3+.

## What the VMM (Virtual Machine Monitor) Does

The name "monitor" comes from 1960s mainframe terminology, where a "monitor" was any program that supervises the execution of other programs. A clearer modern name would be "VM manager" or "VM runtime."

The VMM (e.g. QEMU, Firecracker, Cloud Hypervisor, libkrun) is setup and plumbing code. It:

1. Asks KVM to create a virtual CPU
2. Assigns memory regions to the guest
3. Loads the guest kernel into that memory
4. Tells KVM to start executing in guest mode
5. Handles "VM exits". When the guest does I/O (disk, network), the CPU traps back to the VMM, which emulates the device and resumes the guest.

The VMM does not provide the isolation. **The CPU does.** The VMM is the manager that sets up the jail and handles the guest's I/O requests.

This is why it doesn't matter whether the VMM is a standalone binary (QEMU) or a library linked into a program (libkrun). The isolation is enforced by the CPU hardware via KVM in both cases.

## Containers vs VMs (Virtual Machines)

| | Containers | KVM VMs |
|---|---|---|
| **Kernel** | Shared with host | Separate guest kernel |
| **Isolation enforced by** | Kernel namespaces + cgroups (software) | CPU hardware (VT-x / AMD-V / EL2) |
| **Attack surface** | Any kernel vulnerability is a potential escape | Guest must escape both guest kernel and hypervisor |
| **Overhead** | Near zero | Small (VMM memory + guest kernel) |
