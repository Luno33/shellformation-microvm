# Container Runtimes with VM Isolation

Standard container runtimes (runc, crun) use Linux namespaces and cgroups to isolate processes. They share the host kernel. An alternative class of OCI-compatible runtimes runs each container inside a real VM with its own kernel, providing hardware-level isolation (see [hardware-virtualization.md](hardware-virtualization.md)) while keeping the container UX (Dockerfiles, OCI images, volume mounts).

## krun (Podman)

krun is a variant of crun (Podman's default runtime) compiled with libkrun. Adding `--runtime krun` to any `podman run` command boots the container inside a Kernel-based Virtual Machine (KVM) microVM.

```
podman run --runtime krun --volume $PWD:/work alpine sh
```

- Sub-200ms startup
- virtiofs for host directory sharing
- Direct console attach (no SSH)
- Platforms: Linux/KVM (x86_64, AArch64), macOS/Hypervisor.framework (ARM64)
- Dependencies: Podman, crun/krun, libkrun
- Maintained by Red Hat under the `containers/` GitHub org

**Limitations:** `podman exec` does not enter the microVM (open issue). Max 16 vCPUs. libkrun is still maturing. virtiofs does not prevent guest traversal beyond the shared mount without host-side mount isolation.

## Kata Containers (Docker, Kubernetes)

Kata Containers is an OCI-compatible runtime that runs each container inside a lightweight VM. It supports multiple VMM backends: QEMU, Cloud Hypervisor, or Firecracker.

```
docker run --runtime kata-clh --volume $PWD:/work alpine sh
```

- ~1 second startup
- virtiofs or 9p for host directory sharing (depends on VMM backend)
- 60-120 MB extra memory per pod
- Platforms: Linux/KVM (x86_64, AArch64, s390x)
- Dependencies: Docker or Kubernetes, Kata runtime, chosen VMM
- Maintained by the Kata Containers community (CNCF project)

**Limitations:** heavier than krun. Requires nested virtualization on most clouds.

## Comparison

| | krun (Podman) | Kata Containers (Docker/K8s) |
|---|---|---|
| VMM | libkrun (minimal, Rust) | QEMU, Cloud Hypervisor, or Firecracker |
| Linux | Yes (KVM: x86_64, AArch64) | Yes (KVM: x86_64, AArch64, s390x) |
| macOS | Yes (Hypervisor.framework, ARM64 only) | No |
| Startup | < 200 ms | ~1 second |
| Memory overhead | Single-digit MB | 60-120 MB |
| FS sharing | virtiofs | virtiofs or 9p |
| Maturity | Maturing | Production-grade |
| Ecosystem | Podman | Docker, Kubernetes |

Both need hardware virtualization: KVM on Linux, Hypervisor Framework (HVF) on macOS. Kata is Linux-only. Neither runs on Windows except through a Linux virtual machine such as Windows Subsystem for Linux 2.

## macOS Caveat

macOS has no Linux kernel, so Podman runs all containers inside one long-lived Linux virtual machine (the "podman machine"). On Apple Silicon that machine is itself a libkrun VM via Hypervisor Framework (the `krunkit` provider, now default). So libkrun's real role on macOS is being that single machine, not a microVM per container.

Adding `--runtime krun` would boot a second microVM *inside* the machine, one per container, which needs [nested virtualization](hardware-virtualization.md#nested-virtualization). M1 and M2 lack it, so this is not the supported macOS path. Used directly without Podman (for example via krunvm), libkrun runs on the host with no nesting and works on M1.

This limit affects only VM nesting, [not container nesting](hardware-virtualization.md#nested-virtualization) (Docker-in-Docker), which works fine on any M-chip.

Security tradeoff: the single-machine model gives strong macOS-host isolation but weak isolation between containers, since they share the machine's kernel. One container escape reaches its siblings. Per-container microVMs (the Linux krun path) avoid this by giving each container its own kernel.

## Implications for This Project

On Linux, krun or Kata could replace shellformation with a single command, giving per-container microVM isolation cheaply. There the custom tool's remaining value is what they omit: network egress filtering, credential management, and a security-first workflow.

On Apple Silicon before M3 (M1, M2) the conclusion flips. Per-workload VM isolation requires each VM to run directly on the host through Hypervisor Framework, a single virtualization layer:

- Kata does not run on macOS.
- krun per container hits the nesting limit above and falls back to one shared machine, where containers share a kernel and isolation between them is weak.

A QEMU based tool like this project sidesteps the nesting: it can boot one VM per workload directly on the host via Hypervisor Framework, so per-workload kernel isolation works on M1. On pre-M3 Macs, the QEMU per-workload approach is the only one here that gives each workload its own kernel.
