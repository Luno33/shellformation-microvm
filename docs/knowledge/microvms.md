# MicroVMs

A microVM is a virtual machine configured with a small virtual hardware platform for a particular workload.

## A smaller virtual hardware platform

A **microVM** is a virtual machine that presents a deliberately small set of virtual devices rather than the broad hardware model of a general-purpose PC. It is a design approach, not one fixed device list or machine specification. The chosen virtual machine monitor and machine type determine the platform.

QEMU's x86 `microvm` machine is one example. QEMU describes it as a minimalist platform designed for short-lived guests. Its device set differs from other QEMU machine types (see [QEMU machine models](qemu-machine-models.md)).

QEMU's x86 `microvm` machine is one implementation, not a definition. Its Arm `virt` machine is a separate, general-purpose platform. Whether a VM fits the broader microVM pattern depends on its configured hardware, not its machine type's name.

## The guest is still a virtual machine

A microVM still runs its own guest operating system and kernel. Reducing the virtual device set does not change the hardware-virtualization boundary that isolates the guest from the host (see [hardware virtualization and virtual machine isolation](hardware-virtualization.md)).

## Machine type and boot method are separate

A machine type defines the virtual hardware. The boot method determines how the guest reaches its operating-system kernel. QEMU's x86 `microvm` machine uses `qboot` as its default BIOS, while direct Linux kernel boot is a separate option (see [virtual machine boot](virtual-machine-boot.md)).

Filesystem sharing is also a separate capability provided by virtual devices and host-side support. QEMU's 9P and virtiofs approaches are described in [host directory sharing with virtual machines](host-directory-sharing.md).

## Sources

QEMU system documentation (master, read 2026-12-06):

- The x86 `microvm` machine is a minimalist platform designed for short-lived guests, and documents its device set and default `qboot` BIOS: [x86 `microvm` machine](https://qemu.readthedocs.io/en/master/system/i386/microvm.html).
- The Arm `virt` machine is a generic virtual platform designed for running guests such as Linux, and documents its supported devices: [Arm `virt` machine](https://qemu.readthedocs.io/en/master/system/arm/virt.html).
