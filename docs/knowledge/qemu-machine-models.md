# QEMU Machine Models

A QEMU machine type defines the virtual platform presented to a guest, including its built-in devices and bus layout.

Start with [hardware virtualization](hardware-virtualization.md) for the host, guest, and VMM concepts. [Device interrupts](interrupts.md) defines PCI and MMIO transports and explains how they affect guest notifications.

## What does a machine type define?

QEMU system emulation models a computer with a CPU, memory, and devices. In QEMU's command line, `-machine` selects the machine type, while `-cpu` selects the CPU model. They configure separate parts of the virtual computer.

A machine type describes the platform around the CPU, including its memory map, buses, and built-in devices. Available machine types and options vary by architecture. Run `qemu-system-<architecture> -machine help` to list the types supported by a QEMU binary.

## Machine types vary by architecture

Some machine types reproduce physical hardware. For example, QEMU's `pc-i440fx` models an i440FX PC platform. Other machine types describe platforms designed for virtualization. QEMU's Arm `virt` machine is a general-purpose virtual platform, while its x86 `microvm` machine is designed to use a small set of devices.

## Machine types determine device options

The machine type determines which buses and built-in devices are available. A device must use a bus supported by the selected machine. For example, QEMU documents both PCI and virtio-MMIO devices for the Arm `virt` machine. **Advanced Configuration and Power Interface (ACPI)** is a standard interface between platform firmware and the operating system. Its namespace can describe platform devices and their resources. The x86 `microvm` manual says it does not support ACPI or PCI, while current QEMU source defines optional PCIe support gated on ACPI being enabled. This documentation/source discrepancy makes transport availability version-dependent, so check the manual and source for the QEMU version in use. See [device interrupts](interrupts.md) for more about virtio transports.

Check the documentation for the specific architecture and machine type. QEMU notes that options supported by one machine type may not work on another.

## Versioned machine types

QEMU may provide versioned machine types, such as `pc-q35-8.2`, to preserve machine behavior across QEMU releases and support compatibility, including live migration. An unversioned machine type may track newer behavior. For example, QEMU documents that the unversioned Arm `virt` machine can change between releases, while a versioned type preserves behavior from its named release.

## Sources

QEMU system documentation (master, read 2026-12-05):

- QEMU system emulation models a machine with CPU, memory, and devices. Machine, CPU, device, accelerator, and boot options are separate parts of the command line. The introduction also documents `-machine help`: [Introduction](https://qemu.readthedocs.io/en/master/system/introduction.html).
- `-machine` selects a machine type, `-cpu` selects a CPU model, and versioned machine types support compatibility across QEMU releases: [Invocation](https://qemu.readthedocs.io/en/master/system/invocation.html).
- The i440FX PC machine models an i440FX host PCI bridge and related peripherals: [i440FX PC](https://qemu.readthedocs.io/en/master/system/i386/pc.html).
- The Arm `virt` machine is a general-purpose virtual platform and lists its supported buses and devices: [Arm `virt` machine](https://qemu.readthedocs.io/en/master/system/arm/virt.html).
- The x86 `microvm` manual describes a minimal platform with virtio-MMIO devices and lists its limitations: [x86 `microvm` machine](https://qemu.readthedocs.io/en/master/system/i386/microvm.html).
- Current QEMU source defines an optional `pcie` property and creates the PCIe host bridge when PCIe is enabled and ACPI is enabled. The source and manual therefore disagree about PCIe support: [x86 `microvm` source](https://github.com/qemu/qemu/blob/master/hw/i386/microvm.c) (master, read 2026-12-05).

Linux kernel documentation 7.4.0-rc5 (read 2026-12-05):

- ACPI provides an interface between platform firmware and the operating system and can describe devices and their resources: [ACPI-based device enumeration](https://docs.kernel.org/firmware-guide/acpi/enumeration.html).
