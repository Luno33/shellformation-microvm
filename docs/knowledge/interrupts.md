# Device Interrupts in x86 Virtual Machines

How a virtio device notifies the guest, and why its transport affects the interrupt path.

## What is virtio?

QEMU can emulate many kinds of hardware, including network cards and storage devices. For general virtual machines, QEMU recommends **virtio**, an open standard for virtual devices designed to be efficient to emulate.

A virtio device is a virtual device, such as a disk or network card, whose guest driver uses the virtio standard to communicate with it. A device has a type, such as network or block storage, and a **transport**, the interface used to communicate with the guest. Two virtio transports are **PCI**, the Peripheral Component Interconnect bus, and **MMIO**, memory-mapped I/O, where the guest accesses device registers through memory addresses. The transport determines how the guest communicates with the device, including how it receives notifications.

## What is an interrupt?

An **interrupt** is a signal that tells the guest CPU a device needs attention. For example, a virtio device can notify the guest when it has finished a request. The guest's [kernel](kernel-and-user-space.md#what-the-kernel-does) runs the device driver's interrupt handler to process the completion.

## Two interrupt paths

- **Line-based interrupt.** The device asserts an interrupt line. On x86, the **I/O APIC**, an interrupt controller, routes the line to a guest CPU.
- **Message-signalled interrupt (MSI).** A PCI device writes a message to a special address, causing an interrupt to be delivered to the CPU. **MSI-X** is a PCI capability that lets a device map events to separate message vectors. If message-signalled interrupts are unavailable, a PCI device can use a line-based interrupt.

MMIO virtio devices use a dedicated interrupt signal. PCI virtio devices can map events to MSI-X vectors. For a line-based interrupt on x86, the I/O APIC routes the signal to a guest CPU.

## QEMU and the interrupt controller

With Linux's **Kernel-based Virtual Machine**, abbreviated KVM, QEMU's `kernel-irqchip` option controls whether interrupt-controller handling runs in the kernel or is split between the kernel and QEMU. In split mode, KVM reports an I/O APIC **end-of-interrupt**, abbreviated EOI, to QEMU. QEMU documents that split mode reduces the kernel attack surface, at a performance cost for interrupts that do not use MSI or MSI-X.

## Sources

QEMU documentation 11.1.93 (read 2026-12-05):

- QEMU emulates many device types: [Device Emulation](https://www.qemu.org/docs/master/system/device-emulation.html#emulated-devices).
- QEMU recommends virtio for general virtual machines because it is efficient to emulate: [VirtIO Devices](https://www.qemu.org/docs/master/system/devices/virtio/index.html#virtio-devices).
- The `kernel-irqchip` option and split-mode security/performance tradeoff: [Invocation, x86 options](https://www.qemu.org/docs/master/system/invocation.html#hxtool-4).

Linux kernel documentation 7.4.0-rc5 (read 2026-12-05):

- Virtio is an open standard. PCI and MMIO are transports, and interrupt handling is transport-specific: [Virtio on Linux](https://docs.kernel.org/driver-api/virtio/virtio.html#introduction).
- A virtio device interrupts the guest when it has finished work: [Virtio on Linux, device-driver communication](https://docs.kernel.org/driver-api/virtio/virtio.html#device-driver-communication-virtqueues).
- On x86, the I/O APIC routes hardware interrupts to CPUs: [IO-APIC](https://docs.kernel.org/arch/x86/i386/IO-APIC.html#io-apic).
- In split mode, KVM reports an I/O APIC EOI to userspace: [`KVM_EXIT_IOAPIC_EOI`](https://docs.kernel.org/virt/kvm/api.html#kvm-exit-ioapic-eoi).
- PCI MSI and MSI-X send interrupt messages. If message interrupts cannot be used, a PCI device can use a pin-based interrupt: [MSI HOWTO](https://docs.kernel.org/PCI/msi-howto.html#what-are-msis) and [How to use MSIs](https://docs.kernel.org/PCI/msi-howto.html#how-to-use-msis).

OASIS Virtio Specification 1.3, Committee Specification Draft 01 (read 2026-12-05):

- Virtio device types include network and block storage: sections 5.1 and 5.2 of the [Virtio Specification](https://docs.oasis-open.org/virtio/virtio/v1.3/virtio-v1.3.html).
- PCI virtio devices can map events to MSI-X vectors. MMIO virtio devices use a dedicated interrupt signal: sections 4.1.5.1.2 and 4.2.3.4 of the [Virtio Specification](https://docs.oasis-open.org/virtio/virtio/v1.3/virtio-v1.3.html).
