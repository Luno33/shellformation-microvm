# Interrupts in a Virtual Machine

How a device tells the CPU "I'm done", and how that works inside a virtual machine.

## The "done" signal

A program reads a file. The kernel asks the disk for the bytes. The disk needs a moment, so the CPU does other work, or sleeps. When the bytes are ready, the disk sends a short "done" signal. The CPU stops what it is doing, the kernel picks up the data, and the program continues.

That "done" signal is an **interrupt**. Without it, the CPU would have to keep asking the disk "are you done yet?".

In a virtual machine nothing is physical. The disk, the network card and the CPU are all simulated by a program, the virtual machine monitor. QEMU is one. On Linux it gets help from **KVM**, a part of the Linux kernel that runs the virtual CPU directly on the real CPU, much faster than simulating it.

## Two ways to deliver the signal

**Through a coordinator.** On a PC, older-style devices do not talk to the CPU directly. Each one has its own wire to a chip called the **IOAPIC**. The IOAPIC is a coordinator: it knows which CPU should get each device's signal, and forwards it.

Many devices keep their wire switched on until the CPU has dealt with them, like a doorbell held down until someone answers. This is a **level-triggered** wire. For each such wire, the IOAPIC remembers two things:

- the wire is on: the device wants attention.
- the CPU is busy with it: the signal was already sent, so do not send it again yet.

When the CPU has finished, it tells the IOAPIC "done handling it". This report is called **end of interrupt (EOI)**. The IOAPIC clears "busy", and if the wire is still on, sends the signal again.

**Directly.** Devices on a PCI bus can skip the coordinator. Instead of switching a wire on, the device writes a short message straight to the CPU. This is **MSI-X** (Message Signalled Interrupts). No IOAPIC is involved.

## Which way virtual devices use

Virtual devices in QEMU are usually **virtio** devices: a disk, a network card, a shared folder. They can be attached to the VM in two ways, and each takes a different route:

- **virtio-mmio.** The device sits at a fixed memory address and has one level-triggered wire to the IOAPIC. Every "done" signal goes through the coordinator.
- **virtio-pci.** The device sits on a PCI bus and sends its signals directly, with MSI-X. The guest operating system has to switch MSI-X on. Linux does. A guest that does not gets a wire to the IOAPIC instead, like virtio-mmio.

To see which route a Linux guest uses, read `/proc/interrupts` inside it. Lines labelled `PCI-MSIX` go directly. Lines labelled `IO-APIC` go through the coordinator.

## Who simulates the coordinator

With KVM, someone has to simulate the IOAPIC. QEMU's setting `kernel-irqchip` decides who:

- `on`: the Linux kernel (KVM) simulates it.
- `split`: QEMU simulates it, inside its own process.

The local APIC stays in the kernel in both modes. Only the IOAPIC moves.

[QEMU's documentation](https://github.com/qemu/qemu/blob/2d3df8abca265c9bcc9e438d691d561592060998/qemu-options.hx#L254-L259) explains the trade-off. With `split`, a bug in the simulated coordinator hits QEMU, an ordinary program, instead of the Linux kernel, which controls the whole machine. So `split` is safer. But each time the CPU reports EOI, the report has to leave the kernel and travel to QEMU, so signals through the coordinator are slower. Signals sent directly (MSI-X) are not affected.

Each machine type picks its own default. The standard PC board, `q35`, uses `on`. The minimal board, `microvm`, uses `split`. Some setups require `split`: Intel TDX confidential VMs, and VMs with a virtual IOMMU that remaps interrupts.

## Sources

QEMU 10.2.1 source code (permalinks to commit `2d3df8a`):

- [`qemu-options.hx`](https://github.com/qemu/qemu/blob/2d3df8abca265c9bcc9e438d691d561592060998/qemu-options.hx#L254-L259): the `kernel-irqchip` setting and its trade-off.
- `hw/intc/ioapic.c`: the "on" and "busy" flags of each wire in [`ioapic_set_irq`](https://github.com/qemu/qemu/blob/2d3df8abca265c9bcc9e438d691d561592060998/hw/intc/ioapic.c#L159-L196), and EOI in [`ioapic_eoi_broadcast`](https://github.com/qemu/qemu/blob/2d3df8abca265c9bcc9e438d691d561592060998/hw/intc/ioapic.c#L229-L299).
- virtio-mmio's level-triggered wire: declared in [`virtio-acpi.c`](https://github.com/qemu/qemu/blob/2d3df8abca265c9bcc9e438d691d561592060998/hw/virtio/virtio-acpi.c#L27), raised in [`virtio_mmio_update_irq`](https://github.com/qemu/qemu/blob/2d3df8abca265c9bcc9e438d691d561592060998/hw/virtio/virtio-mmio.c#L539-L551).
- virtio-pci's MSI-X, or the wire when MSI-X is off: [`virtio_pci_notify`](https://github.com/qemu/qemu/blob/2d3df8abca265c9bcc9e438d691d561592060998/hw/virtio/virtio-pci.c#L73-L85).
- Default settings: [`q35`](https://github.com/qemu/qemu/blob/2d3df8abca265c9bcc9e438d691d561592060998/hw/i386/pc_q35.c#L364), [`microvm`](https://github.com/qemu/qemu/blob/2d3df8abca265c9bcc9e438d691d561592060998/hw/i386/microvm.c#L665).
- Setups that require `split`: [Intel TDX](https://github.com/qemu/qemu/blob/2d3df8abca265c9bcc9e438d691d561592060998/target/i386/kvm/tdx.c#L702-L705), [IOMMU interrupt remapping](https://github.com/qemu/qemu/blob/2d3df8abca265c9bcc9e438d691d561592060998/hw/i386/x86-iommu.c#L116-L119).
