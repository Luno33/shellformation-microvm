![ShellFormation](assets/logo/dist/logo-dark-banner-rounded.svg)

# ShellFormation

ShellFormation runs coding agents and other shell workloads in disposable Linux VMs on Linux and macOS. Ready-to-build cloud-init examples are included for [OpenCode](https://opencode.ai), [Pi](https://pi.dev), and [Claude Code](https://claude.com/claude-code). Build a guest image once, then each run starts a fresh VM with its own kernel and throwaway disk, with your project directory mounted at the same path inside the guest.

Unlike conventional Linux containers, which share the host kernel, each workload runs inside a VM behind a hardware-virtualization boundary. ShellFormation is a single-file shell script, with QEMU as its main host dependency and no container engine required. For background, see [container isolation](docs/knowledge/container-isolation.md).

## Security model

Each VM boots its own kernel, isolated from the host by hardware virtualization (KVM on Linux, Hypervisor Framework on macOS, see [hardware-virtualization.md](docs/knowledge/hardware-virtualization.md)): a compromised guest cannot read host memory or processes.

That isolation stops at the kernel boundary. Two things it does **not** cover:

- **Network egress.** The guest has full, unfiltered outbound network access. Anything running inside it, including the workload itself, can reach the internet.
- **Mounted directories.** Whatever you mount with `-v`, read-only or not, is fully readable (and writable, unless `:ro`) by whatever runs inside the guest, with your own permissions: file modes and symlinks it creates are real on the host. Never mount credentials, keys, or other secrets the workload doesn't need.

## Prerequisites

| Platform | Install |
|----------|---------|
| Linux (x86_64) | `sudo apt install qemu-system-x86 qemu-utils` |
| macOS (Apple Silicon, Intel) | `brew install qemu` |

QEMU is the main dependency, also required, normally already present: `python3`, `curl`, `openssh-client`, `shasum`.

## Setup

Add to your shell config (`~/.bashrc` or `~/.zshrc`):

```bash
alias shellformation='/path/to/shellformation-microvm/shellformation.sh'
```

## Usage

Build an image once from a cloud-init file, from anywhere the file lives on disk. It persists and is reused by every later run:

```bash
shellformation build -f <name>.cloud-init.yaml
```

Then, from everywhere, `run` mounts whatever directory you're in:

```bash
cd ~/Projects/my-app
shellformation run <image>                                   # boot the named image, mount $PWD at the same path, run its entrypoint, destroy on exit
shellformation run <image> -v ~/datasets:/data               # also mount an extra host folder, read-write
shellformation run <image> -v ~/notes:/notes:ro              # :ro mounts read-only
shellformation run <image> -e MY_API_KEY=secret              # set an extra env var for this invocation
shellformation run <image> ls -la                            # run an arbitrary command instead of the entrypoint
shellformation build -f <name>.cloud-init.yaml [-t <image>]  # build a named image, tag defaults to the file's basename
shellformation images                                        # list built images
shellformation rmi <image>                                   # remove a built image
shellformation list                                          # show running VMs (alias: ps)
shellformation ssh <id>                                      # SSH into a running VM
shellformation stop <id>                                     # stop a specific VM
shellformation stop --all                                    # stop all VMs
shellformation --help                                        # show help
```

For example, building the shipped OpenCode config from the repo root, then running it against a scratch directory (`run` mounts `$PWD` read-write, see [Shared directories](#shared-directories) below, so point it at a workspace you're fine with an agent editing, not the repo itself):

```bash
shellformation build -f examples/opencode.cloud-init.yaml
mkdir -p /tmp/scratch && cd /tmp/scratch
shellformation run opencode
```

Provisioning comes from a cloud-init file, and its name must end in `.cloud-init.yaml` (the example above builds the `opencode` image from `opencode.cloud-init.yaml`). Multiple images can coexist, each built and run under its own name. Two more examples ship the same way: `examples/pi.cloud-init.yaml` and `examples/claude-code.cloud-init.yaml`.

By default (no `cmd`, as in `shellformation run opencode` above), `run` execs the image's `/etc/shellformation/entrypoint` if the cloud-init file baked one in (a `write_files` entry, see `examples/opencode.cloud-init.yaml`), else drops into a login shell. Passing a `cmd`, as with `ls -la` above, replaces that entrypoint entirely for the invocation. Each invocation gets its own isolated VM; multiple instances run concurrently.

## Configuration

### VM resources

Defaults are 2 GB RAM, 2 CPUs, and 10 GB disk. Override per invocation with environment variables:

```bash
SHELLFORMATION_RAM=4G SHELLFORMATION_CPUS=4 SHELLFORMATION_DISK_SIZE=20G shellformation run opencode
```

`run` gives up if the VM is not reachable within 120 seconds and shows the guest's last console lines. Change the limit with `SHELLFORMATION_BOOT_TIMEOUT=<seconds>`.

To change defaults permanently, edit the values at the top of `shellformation.sh`.

### Shared directories

Your current working directory is always mounted read-write into the VM, at the identical absolute path rather than remapped under the guest user's home. A workload may embed or print its working path, so keeping it identical avoids that path looking wrong from inside the guest. Add extra folders per invocation with `-v`/`--volume <host>:<guest>[:ro]`, repeatable.

### Environment variables

Set extra environment variables for a single invocation with `-e`/`--env KEY=VALUE`, repeatable. Visible to both the entrypoint and to a `cmd` you pass instead of it.

### Data location

Images, running-instance state, and the SSH key are kept in `~/.shellformation`. Override with `SHELLFORMATION_DATA=<path>` to use a different location, e.g. to isolate a test run from your everyday images.

The SSH key is generated once and baked into every image at build time, then reused for every `run` of that image. Only the VM itself is ephemeral, the key that gets you into it is not.

## Rebuild

Remove the image, then build it again:

```bash
shellformation rmi <image>
shellformation build -f <name>.cloud-init.yaml [-t <image>]
```

## Further reading

- [container-isolation.md](docs/knowledge/container-isolation.md): how Linux containers, virtual machines, and VM-backed container runtimes differ
- [kernel-and-user-space.md](docs/knowledge/kernel-and-user-space.md): CPU privilege levels, system calls and device files
- [hardware-virtualization.md](docs/knowledge/hardware-virtualization.md): how hardware virtualization and nested virtualization work
- [interrupts.md](docs/knowledge/interrupts.md): how a virtual device signals the CPU, through the IOAPIC or directly over PCI
- [qemu-machine-models.md](docs/knowledge/qemu-machine-models.md): how QEMU machine types define a guest platform and its devices
- [virtual-machine-boot.md](docs/knowledge/virtual-machine-boot.md): firmware boot, direct Linux boot, and the initramfs
- [host-directory-sharing.md](docs/knowledge/host-directory-sharing.md): how 9P and virtiofs expose a host directory to a guest
- [microvms.md](docs/knowledge/microvms.md): what microVMs are, how their machine model differs from the boot method, and how they retain VM isolation
- [guest.md](docs/guest.md): what the guest VM is made of and how cloud-init provisions it
- [supply-chain-verification.md](docs/knowledge/supply-chain-verification.md): what checksums, signatures, and reproducible builds can and cannot establish

Contributing or hacking on ShellFormation itself? See [CONTRIBUTING.md](CONTRIBUTING.md).

## Disclaimer

This project is not affiliated with or endorsed by any third-party tool referenced in its example configs. It is provided as-is with no warranty (see `LICENSE`). Running it, and any workload inside it, is at your own risk.
