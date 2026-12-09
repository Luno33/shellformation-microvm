# Virtual Machine Boot

A guest can start through firmware and a bootloader, or QEMU can load a Linux kernel directly.

For host, guest, and VMM concepts, see [hardware virtualization](hardware-virtualization.md). [Kernel and user space](kernel-and-user-space.md) introduces the kernel. [QEMU machine models](qemu-machine-models.md) explains the virtual platform the guest sees.

## Firmware boot

**Firmware** is software that runs when the guest starts, initializes its platform, and selects boot software. A **bootloader** is software that loads the operating-system kernel and starts it. In a firmware boot, the guest CPU starts by executing firmware provided to the virtual machine. The firmware commonly selects a bootloader on a virtual disk.

The firmware and bootloader run inside the VM. QEMU models the virtual hardware on which they run.

## Direct Linux boot

QEMU can load a Linux kernel image from the host using `-kernel`, pass an optional initial RAM filesystem using `-initrd`, and provide kernel arguments using `-append`. In this direct Linux boot path, QEMU loads the kernel into guest memory and starts it rather than having guest firmware find a bootloader on disk.

The kernel command line configures the kernel. For example, `root=/dev/vda1` identifies a root filesystem device, while `console=ttyS0` selects a console. The right device names depend on the guest platform.

## Kernel, root filesystem, and init

The **kernel** and the **root filesystem** are separate parts of a Linux guest. The root filesystem provides the files and programs used in user space, including the initial process. The kernel starts an **init** process as process ID 1, and that process brings up the remaining user-space services.

An **initramfs** is an early filesystem archive that the kernel unpacks during boot. It can contain an `/init` program that locates and mounts another root filesystem, or it can provide the complete environment itself. An initramfs is separate from the root filesystem on a disk, and is optional when the kernel can access and mount the root filesystem without it.

## Boot method and machine type are separate

A machine type defines virtual hardware. A boot method defines how execution reaches the operating-system kernel. A minimal virtual machine is not necessarily firmware-free: QEMU documents `qboot` as the default BIOS for its x86 `microvm` machine. Direct kernel boot is a separate way to start Linux.

QEMU uses `-kernel` in two different boot flows:

- **Direct boot:** QEMU loads and starts Linux without running guest firmware.
- **UEFI secure boot:** **Unified Extensible Firmware Interface (UEFI)** firmware starts first. QEMU's `-kernel` option tells it which Linux image to boot, and `-shim` supplies a program that verifies the kernel.

To tell whether firmware runs, check the full QEMU configuration, not just whether it includes `-kernel`.

## Sources

QEMU system documentation (master, read 2026-12-05):

- Direct Linux boot uses `-kernel`, `-append`, and optional `-initrd`. QEMU also documents a UEFI-plus-kernel path using `-shim`: [Direct Linux Boot](https://qemu.readthedocs.io/en/master/system/linuxboot.html).
- QEMU's x86 `microvm` machine uses `qboot` as its BIOS by default: [x86 `microvm` machine](https://qemu.readthedocs.io/en/master/system/i386/microvm.html).

Linux kernel documentation 7.4.0-rc5 (read 2026-12-05):

- The kernel unpacks initramfs into rootfs and can run its `/init` to locate and mount another root filesystem: [Ramfs, rootfs and initramfs](https://docs.kernel.org/filesystems/ramfs-rootfs-initramfs.html).

Linux kernel documentation 7.4.0-rc6 (read 2026-12-07):

- The kernel runs `/init` from initramfs as process ID 1 when present. That process can mount the real root filesystem; otherwise the kernel can mount a root partition and execute an init program from it: [Ramfs, rootfs and initramfs](https://docs.kernel.org/filesystems/ramfs-rootfs-initramfs.html).
