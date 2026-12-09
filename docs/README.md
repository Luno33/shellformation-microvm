# Knowledge Documents

These documents explain project-independent concepts that help readers understand ShellFormation. Each page covers one topic and cites its sources.

- [Container Isolation](knowledge/container-isolation.md): how Linux containers, virtual machines, and VM-backed container runtimes differ
- [Kernel and User Space](knowledge/kernel-and-user-space.md): CPU privilege levels, system calls, and device files
- [Hardware Virtualization and Virtual Machine Isolation](knowledge/hardware-virtualization.md): how hardware virtualization and nested virtualization work
- [Device Interrupts in x86 Virtual Machines](knowledge/interrupts.md): how virtual devices notify the CPU through the IOAPIC or PCI
- [QEMU Machine Models](knowledge/qemu-machine-models.md): how QEMU machine types define a guest platform and its devices
- [Virtual Machine Boot](knowledge/virtual-machine-boot.md): firmware boot, direct Linux boot, and the initramfs
- [Cloud-init Provisioning](knowledge/cloud-init-provisioning.md): datasources, first-boot configuration, command hooks, and merging cloud-config
- [systemd Boot and Unit Dependencies](knowledge/systemd-startup.md): unit ordering, boot delays, filesystem mounts, and unit activation
- [Host Directory Sharing with Virtual Machines](knowledge/host-directory-sharing.md): how 9P and virtiofs expose a host directory to a guest
- [MicroVMs](knowledge/microvms.md): what microVMs are, how their machine model differs from the boot method, and how they retain VM isolation
- [Supply-Chain Verification](knowledge/supply-chain-verification.md): what checksums, signatures, and reproducible builds can and cannot establish
