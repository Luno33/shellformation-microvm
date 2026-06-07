# OpenCode VM

A security-first isolated shell runner built on QEMU as its only dependency. It boots any workload (today the [OpenCode](https://opencode.ai) CLI) in an ephemeral virtual machine with its own kernel: disk changes are discarded on shutdown, and your project directory is mounted read-write via 9p.

Each workload gets one VM booted directly on the host hypervisor, so there is no nesting and nothing runs when idle. This is a deliberate alternative to runtimes like [krun and Kata](docs/container-vm-runtimes.md), which on macOS run a microVM inside an always-on Linux machine.

## Prerequisites

| Platform | Install |
|----------|---------|
| Linux (x86_64) | `sudo apt install qemu-system-x86 qemu-utils` |
| macOS (Apple Silicon) | `brew install qemu` |

QEMU is the main dependency, also required, normally already present: `python3`, `curl`, `openssh-client`.

## Setup

Add to your shell config (`~/.bashrc` or `~/.zshrc`):

```bash
alias opencode='/path/to/opencode-vm/opencode.sh'
```

The default config expects a local llama.cpp server. Start one with:

```bash
llama-server -m model.gguf --host 0.0.0.0 --port 8080
```

To use a different provider, edit `~/.opencode-config/opencode/opencode.jsonc`.

## Usage

```bash
cd ~/Projects/my-app
opencode                # boot VM, mount $PWD, open CLI, destroy on exit
opencode build          # build base image manually (auto on first run)
opencode list           # show running VMs
opencode ssh <id>       # SSH into a running VM
opencode stop <id>      # stop a specific VM
opencode stop --all     # stop all VMs
opencode --help         # show help
```

Any unrecognized arguments are forwarded to OpenCode inside the VM. Each invocation gets its own isolated VM; multiple instances run concurrently.

## Configuration

### VM resources

Defaults are 2 GB RAM, 2 CPUs, and 10 GB disk. Override per invocation with environment variables:

```bash
OC_RAM=4G OC_CPUS=4 OC_DISK_SIZE=20G opencode
```

To change defaults permanently, edit the values at the top of `opencode.sh`.

### OpenCode config

On first run, default configs are written to `~/.opencode-config/opencode/` and mounted into the VM. Edit `opencode.jsonc` to change the model provider, base URL, or permissions. Edit `tui.jsonc` for UI settings.

The default provider is configured for a llama.cpp server at `http://10.0.2.2:8080/v1` (`10.0.2.2` is the host IP as seen from inside QEMU user networking). If your inference server runs on a different machine, update `baseURL` accordingly. The VM can reach any routable address.

### Shared directories

Your current working directory is always mounted into the VM. The `OC_SHARES` array in `opencode.sh` controls additional shared directories; by default it includes the OpenCode config directory.

## Rebuild

Delete the base image and the next `opencode` invocation will rebuild it automatically:

```bash
rm ~/.opencode-config/images/opencode.qcow2
```

## Disclaimer

This project is not affiliated with or endorsed by [OpenCode](https://opencode.ai).
