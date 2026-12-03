# Interrupts in a Virtual Machine

How a virtual device on x86 tells the CPU "I'm done", and the two routes that signal can take.

## The "done" signal

A program reads a file. The kernel asks the disk for the bytes, and the CPU does other work meanwhile. When the bytes are ready, the disk sends a short "done" signal. The CPU stops what it is doing, and the kernel picks up the data. That signal is an **interrupt**.

In a virtual machine the devices are simulated by a program, the **virtual machine monitor**. QEMU is one. On Linux it gets help from **KVM**, the part of the Linux kernel that runs the virtual CPU on the real CPU.

## Two routes

- **Through a middleman.** On an x86 PC, the device has a wire to a chip called the **IOAPIC**, which forwards the signal to a CPU. The device keeps its wire on until it has been dealt with, like a doorbell held down until someone answers. This is a **level-triggered** wire. So once the IOAPIC has forwarded the signal, it marks the wire "busy" and does not forward it again. When the CPU has handled it, it reports back to the IOAPIC. That report is the **end of interrupt (EOI)**. The IOAPIC clears "busy", and forwards the signal again if the wire is still on. If an EOI is lost, "busy" is never cleared, and that device's signals never reach the CPU again.
- **Directly.** A device on a PCI bus writes a short message straight to the CPU. This is **MSI-X** (Message Signalled Interrupts). No IOAPIC is involved.

Virtual devices in QEMU are usually **virtio** devices: a disk, a network card, a shared folder. How a virtio device is attached decides its route:

- **virtio-mmio** goes through the IOAPIC.
- **virtio-pci** goes directly, once the guest switches MSI-X on. Linux does.

Inside a Linux guest, `/proc/interrupts` shows the route: lines labelled `PCI-MSIX` go directly, lines labelled `IO-APIC` go through the middleman.

## Who simulates the middleman

With KVM, QEMU's `kernel-irqchip` setting decides who simulates the IOAPIC: the Linux kernel (`on`) or QEMU itself (`split`). `split` is safer, because a bug in the simulation hits QEMU, an ordinary program, instead of the kernel, which controls the whole machine. But the middleman route gets slower, because every EOI has to travel from the kernel to QEMU. The direct route is unaffected.

The standard PC board, `q35`, defaults to `on`. The minimal board, `microvm`, defaults to `split`.

## Sources

QEMU 10.2.1 source code (permalinks to commit `2d3df8a`):

- [`qemu-options.hx`](https://github.com/qemu/qemu/blob/2d3df8abca265c9bcc9e438d691d561592060998/qemu-options.hx#L254-L259): the `kernel-irqchip` setting, `split` safer but slower for interrupts that are not MSI.
- The IOAPIC's "busy" flag (`IOAPIC_LVT_REMOTE_IRR`): set when forwarding and blocking a resend in [`ioapic_service`](https://github.com/qemu/qemu/blob/2d3df8abca265c9bcc9e438d691d561592060998/hw/intc/ioapic.c#L116-L125) and [`ioapic_set_irq`](https://github.com/qemu/qemu/blob/2d3df8abca265c9bcc9e438d691d561592060998/hw/intc/ioapic.c#L178-L183), cleared on EOI in [`ioapic_eoi_broadcast`](https://github.com/qemu/qemu/blob/2d3df8abca265c9bcc9e438d691d561592060998/hw/intc/ioapic.c#L269-L276).
- virtio-mmio's IOAPIC wire: declared in [`virtio-acpi.c`](https://github.com/qemu/qemu/blob/2d3df8abca265c9bcc9e438d691d561592060998/hw/virtio/virtio-acpi.c#L27), raised in [`virtio_mmio_update_irq`](https://github.com/qemu/qemu/blob/2d3df8abca265c9bcc9e438d691d561592060998/hw/virtio/virtio-mmio.c#L539-L551).
- virtio-pci's MSI-X, or the wire when MSI-X is off: [`virtio_pci_notify`](https://github.com/qemu/qemu/blob/2d3df8abca265c9bcc9e438d691d561592060998/hw/virtio/virtio-pci.c#L73-L85).
- Default settings: [`q35`](https://github.com/qemu/qemu/blob/2d3df8abca265c9bcc9e438d691d561592060998/hw/i386/pc_q35.c#L364), [`microvm`](https://github.com/qemu/qemu/blob/2d3df8abca265c9bcc9e438d691d561592060998/hw/i386/microvm.c#L665).

Linux 6.8 source code (tag `v6.8`):

- With `split`, EOI leaves the kernel for QEMU: [`KVM_EXIT_IOAPIC_EOI`](https://github.com/torvalds/linux/blob/v6.8/Documentation/virt/kvm/api.rst?plain=1#L6775-L6780).
- virtio-pci tries MSI-X first: [`vp_find_vqs`](https://github.com/torvalds/linux/blob/v6.8/drivers/virtio/virtio_pci_common.c#L399-L420).
- `/proc/interrupts` labels: [`PCI-MSIX`](https://github.com/torvalds/linux/blob/v6.8/drivers/pci/msi/irqdomain.c#L215), [`IO-APIC`](https://github.com/torvalds/linux/blob/v6.8/arch/x86/kernel/apic/io_apic.c#L1978).
