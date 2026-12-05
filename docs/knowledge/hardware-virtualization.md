# Hardware Virtualization and Virtual Machine Isolation

A **host** is the physical computer and operating system that runs virtual machines. Hardware virtualization lets it run a guest operating system while controlling the guest's access to the processor and memory.

## Guest execution

A **virtual machine (VM)** is a software-defined computer that runs a **guest** operating system. With hardware acceleration, the guest executes instructions on the physical CPU using its virtualization support.

The CPU transfers control to host virtualization software when an event configured for interception occurs. This transfer is a **VM exit**. For example, an access to a device that the host must emulate can cause an exit. The host handles the event and resumes the guest. Ordinary guest instructions continue on the CPU without exiting.

On Linux, the [kernel](kernel-and-user-space.md#what-the-kernel-does) provides hardware-assisted virtualization through **Kernel-based Virtual Machine (KVM)**. On macOS, QEMU can use Apple's **Hypervisor framework (HVF)** for hardware acceleration. A **virtual machine monitor (VMM)** is the host program that creates and manages a VM. QEMU is a VMM: it models the virtual machine and its devices, and can use a host accelerator such as KVM or HVF for hardware-accelerated guest execution.

## Memory isolation through address translation

The guest operating system uses its own page tables to translate guest virtual addresses into **guest physical addresses**, addresses in the VM's view of physical memory. A **second-stage translation** maps guest physical addresses to host physical memory. The host virtualization software configures which host memory backs the guest, so the guest cannot access memory outside its assigned mappings.

## Hardware acceleration and emulation

Hardware acceleration depends on the host CPU architecture and the virtualization accelerator. When an accelerator does not support the guest architecture, QEMU can instead use its **Tiny Code Generator (TCG)** to translate guest instructions in software. Software emulation can run a guest architecture that differs from the host, but is distinct from hardware-accelerated execution.

## Nested virtualization

**Nested virtualization** means running a **hypervisor**, software that creates and runs VMs, inside a guest so that guest can run another VM. The outer virtualization layer must support nesting and expose the required CPU virtualization features to the guest.

## Sources

Linux kernel documentation 7.4.0-rc5 (read 2026-12-05):

- KVM provides the kernel API for creating VMs and virtual CPUs, mapping guest memory, and running virtual CPUs: [KVM API](https://docs.kernel.org/virt/kvm/api.html#general-description), [`KVM_CREATE_VCPU`](https://docs.kernel.org/virt/kvm/api.html#kvm-create-vcpu), [`KVM_RUN`](https://docs.kernel.org/virt/kvm/api.html#kvm-run), and [`KVM_SET_USER_MEMORY_REGION`](https://docs.kernel.org/virt/kvm/api.html#kvm-set-user-memory-region).
- VM exits for device I/O and memory-mapped I/O are described by [`KVM_EXIT_IO`](https://docs.kernel.org/virt/kvm/api.html#kvm-exit-io) and [`KVM_EXIT_MMIO`](https://docs.kernel.org/virt/kvm/api.html#kvm-exit-mmio).
- Nested paging translates guest physical addresses to host physical addresses. KVM identifies preventing access to unassigned host memory as a security requirement: [x86 KVM MMU](https://docs.kernel.org/virt/kvm/x86/mmu.html#translation).
- A nested guest runs inside another guest, and requires virtualization support from the outer level: [Running nested guests with KVM](https://docs.kernel.org/virt/kvm/x86/running-nested-guests.html).

QEMU system manual (master, read 2026-12-05):

- QEMU models a machine, lists KVM on Linux and HVF on macOS as accelerators, and supports software emulation with TCG: [Introduction](https://qemu.readthedocs.io/en/master/system/introduction.html).
