# Container Isolation

Linux containers isolate processes through kernel features, while virtual machines run a separate guest kernel. A runtime can combine both approaches to keep the container workflow and add a VM boundary.

This builds on [hardware virtualization](hardware-virtualization.md), which explains how a guest VM is isolated from its host.

## Linux containers share a kernel

A **Linux container** is a set of processes isolated using facilities provided by the Linux kernel. The Open Container Initiative (OCI) runtime specification describes Linux containers using kernel features such as namespaces, control groups, capabilities, Linux Security Modules, and filesystem restrictions.

A **namespace** makes selected system resources appear separate to processes in that namespace. For example, a process ID namespace gives its processes an isolated view of process IDs. A **control group**, or **cgroup**, organizes processes and controls their use of resources such as CPU and memory.

These mechanisms isolate processes, but they do not give each container its own kernel. Processes in containers on the same Linux host still use that host's kernel. A kernel vulnerability can therefore cross container boundaries, depending on the vulnerability and the protections configured by the runtime.

## Virtual machines run a guest kernel

A **virtual machine (VM)** runs a guest operating system with its own kernel. The host's virtual machine monitor controls the guest's access to virtual hardware and memory. A compromised guest does not thereby gain access to host memory or processes, though the host's virtual machine monitor and any host resources explicitly shared with the guest remain relevant to security.

## Combining OCI workflows with VM isolation

OCI compatibility describes container images and runtime interfaces. It does not determine which kernel runs a workload. A **VM-backed container runtime** keeps the container workflow but runs the workload under a guest kernel instead of directly under the host kernel.

Kata Containers starts a guest VM, then runs the requested workload as a Linux container inside it. The guest kernel uses namespaces and cgroups to isolate that workload from other processes in the guest. The VM boundary separates the guest from the host. The container mechanisms isolate processes within the guest.

Apple's `container` tool takes a different approach: it creates one lightweight VM per container and runs an OCI-compatible image in that VM. Here, the VM is the per-container isolation boundary.

VM isolation does not automatically filter network traffic or make shared files private. Those protections depend on the network and filesystem configuration around the VM. See [host directory sharing](host-directory-sharing.md) for how a guest accesses host files through a virtual filesystem device.

## Sources

Open Container Initiative Runtime Specification v1.2.1 (read 2026-12-06):

- The Linux container configuration uses namespaces, cgroups, capabilities, Linux Security Modules, and filesystem restrictions: [Linux Container Configuration](https://github.com/opencontainers/runtime-spec/blob/v1.2.1/config-linux.md).

Linux man-pages 6.19 (read 2026-12-06):

- Namespaces isolate selected global resources for processes and are used to implement containers: [`namespaces(7)`](https://man7.org/linux/man-pages/man7/namespaces.7.html).

Linux kernel documentation 7.4.0-rc5 (read 2026-12-06):

- Cgroups organize processes hierarchically and distribute resources under configured controls: [Control Group v2](https://docs.kernel.org/admin-guide/cgroup-v2.html).

Kata Containers architecture documentation (main, read 2026-12-06):

- Kata launches a VM for a workload and uses namespaces and cgroups inside the guest to isolate processes: [Kata Containers Architecture](https://github.com/kata-containers/kata-containers/blob/main/docs/design/architecture/README.md).

Apple container documentation (main, read 2026-12-06):

- `container` runs one lightweight VM per container, uses the Virtualization framework, and consumes OCI-compatible images: [README](https://github.com/apple/container) and [Technical Overview](https://github.com/apple/container/blob/main/docs/technical-overview.md).
