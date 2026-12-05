# Container Runtimes with VM Isolation

Standard container runtimes (runc, crun) use Linux namespaces and cgroups to isolate processes. They share the host kernel. An alternative class of OCI-compatible runtimes runs each container inside a real VM with its own kernel, providing hardware-level isolation (see [hardware-virtualization.md](knowledge/hardware-virtualization.md)) while keeping the container UX (Dockerfiles, OCI images, volume mounts).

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

## Apple container (Apple Silicon)

`container` is Apple's own tool for running Linux containers, announced at WWDC 2025 and open-sourced under Apache-2.0 (github.com/apple/container). It is built on the Containerization Swift package and boots one lightweight virtual machine per container directly on the host through the Virtualization framework, no nested virtualization involved.

```
container run --volume $PWD:/work alpine sh
```

- One VM per container, each with its own kernel: the same per-workload isolation model as krun and Kata, native to macOS
- Boots directly on the host hypervisor, so it works on any Apple Silicon Mac (M1 and later), not just M3+
- OCI-compatible: pulls and runs standard container images, the same registries Docker and Podman use
- Platforms: macOS 26 and later, Apple Silicon only, no Intel Macs, no Linux
- Dependencies: none beyond the OS itself
- Maintained by Apple

**Limitations:** macOS only, and only macOS 26 and later. Full container-to-container networking also needs macOS 26, containers can't reach each other over the network on macOS 15. Young project, under active development, published boot-time and memory-overhead figures were not found to cite here.

## Comparison

| | krun (Podman) | Kata Containers (Docker/K8s) | Apple container |
|---|---|---|---|
| VMM | libkrun (minimal, Rust) | QEMU, Cloud Hypervisor, or Firecracker | Virtualization framework (via Containerization) |
| Linux | Yes (KVM: x86_64, AArch64) | Yes (KVM: x86_64, AArch64, s390x) | No |
| macOS | Yes (Hypervisor.framework, ARM64 only) | No | Yes (Apple Silicon only, macOS 26+) |
| Startup | < 200 ms | ~1 second | not published |
| Memory overhead | Single-digit MB | 60-120 MB | not published |
| FS sharing | virtiofs | virtiofs or 9p | selective host-path mounts via Virtualization framework |
| Maturity | Maturing | Production-grade | Young, active development |
| Ecosystem | Podman | Docker, Kubernetes | Apple, OCI-compatible |

krun and Kata both need hardware virtualization: KVM on Linux, Hypervisor Framework (HVF) on macOS. Kata is Linux-only, Apple container is macOS-only. None of the three runs on Windows except through a Linux virtual machine such as Windows Subsystem for Linux 2.

## macOS Caveat

macOS has no Linux kernel, so Podman runs all containers inside one long-lived Linux virtual machine (the "podman machine"). On Apple Silicon that machine is itself a libkrun VM via Hypervisor Framework (the `krunkit` provider, now default). So libkrun's real role on macOS is being that single machine, not a microVM per container.

Adding `--runtime krun` would boot a second microVM *inside* the machine, one per container, which needs [nested virtualization](knowledge/hardware-virtualization.md#nested-virtualization). M1 and M2 lack it, so this is not the supported macOS path. Used directly without Podman (for example via krunvm), libkrun runs on the host with no nesting and works on M1.

This limit affects only VM nesting, [not container nesting](knowledge/hardware-virtualization.md#nested-virtualization) (Docker-in-Docker), which works fine on any M-chip.

Security tradeoff: the single-machine model gives strong macOS-host isolation but weak isolation between containers, since they share the machine's kernel. One container escape reaches its siblings. Per-container microVMs (the Linux krun path) avoid this by giving each container its own kernel.

## Implications for This Project

On Linux, krun or Kata could replace shellformation with a single command, giving per-container microVM isolation cheaply. Neither this project nor those alternatives address network egress filtering or credential management today, both remain open problems regardless of which tool is used.

On Apple Silicon, Apple's own `container` tool now closes the gap this section used to describe. Before it existed, getting a kernel per workload on M1 and M2 needed a tool that boots directly on Hypervisor Framework instead of nesting inside Podman's shared machine, since neither Kata nor krun-in-Podman could do that on those chips. `container` does exactly this natively: one VM per workload, no nesting, working from M1 onward once the host runs macOS 26.

That leaves shellformation's case on macOS as ergonomic and structural, not "the only way to get a kernel per workload": a full generic VM (systemd, apt, SSH) rather than an OCI container, the same tool and cloud-init format across Linux and macOS, and no dependency beyond QEMU itself.
