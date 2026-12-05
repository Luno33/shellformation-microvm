# Kernel Space and User Space

Linux runs ordinary programs with less privilege than the kernel and provides controlled ways for them to request kernel services.

## What the kernel does

The **kernel** is the part of an operating system that provides services to programs and mediates their access to system resources.

## Kernel and user space

**Kernel space** is where the Linux kernel and its in-kernel device drivers run with privileges ordinary programs lack. **User space** is where ordinary programs run, including applications, shells, and background services. The processor runs kernel code in **kernel mode** and programs in **user mode**.

When a program requests a service from the kernel, control passes to the kernel, which handles the request and checks permissions before returning control to the program.

## System calls

A **system call** is the fundamental interface a program uses to request a service from the Linux kernel. Programs usually make system calls through library functions.

## Device files

A **device file** is a special file that represents a device or kernel interface. Linux systems usually place device files under `/dev`. A program opens one to get a **file descriptor**, an identifier it can use in later system calls.

Linux exposes its **Kernel-based Virtual Machine (KVM)** interface as `/dev/kvm`, a device file used by programs to create and run virtual machines.

## Sources

Linux man-pages 6.19 (read 2026-12-05):

- The kernel handles system calls, switching to kernel mode and returning to user mode: [`intro(2)`](https://man7.org/linux/man-pages/man2/intro.2.html#DESCRIPTION).
- System calls provide the application-to-kernel interface, and programs usually use library wrappers to make them: [`syscalls(2)`](https://man7.org/linux/man-pages/man2/syscalls.2.html#DESCRIPTION).
- Linux checks permissions on privileged operations: [`capabilities(7)`](https://man7.org/linux/man-pages/man7/capabilities.7.html#DESCRIPTION).
- Linux special files, including device files, are found under `/dev`: [`intro(4)`](https://man7.org/linux/man-pages/man4/intro.4.html#FILES).
- Opening a file returns a file descriptor: [`open(2)`](https://man7.org/linux/man-pages/man2/open.2.html#DESCRIPTION).

Linux kernel documentation (KVM API, version 7.4.0-rc5, read 2026-12-05):

- Opening `/dev/kvm` to access the KVM interface: [General description](https://docs.kernel.org/virt/kvm/api.html#general-description).
- Creating and running a VM: [`KVM_CREATE_VM`](https://docs.kernel.org/virt/kvm/api.html#kvm-create-vm) and [`KVM_RUN`](https://docs.kernel.org/virt/kvm/api.html#kvm-run).
