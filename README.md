# Shellformation

A security-first isolated shell runner built on QEMU as its main dependency. It boots any workload (examples ship for the [OpenCode](https://opencode.ai), [Pi](https://pi.dev), and [Claude Code](https://claude.com/claude-code) coding agents) in an ephemeral virtual machine with its own kernel: disk changes are discarded on shutdown, and your project directory is mounted read-write via 9p.

Each workload gets one VM booted directly on the host hypervisor, so there is no nesting and nothing runs when idle. This is a deliberate alternative to runtimes like [krun and Kata](docs/container-vm-runtimes.md), which on macOS run a microVM inside an always-on Linux machine.

## Prerequisites

| Platform | Install |
|----------|---------|
| Linux (x86_64) | `sudo apt install qemu-system-x86 qemu-utils` |
| macOS (Apple Silicon) | `brew install qemu` |

QEMU is the main dependency, also required, normally already present: `python3`, `curl`, `openssh-client`, `shasum`.

## Setup

Add to your shell config (`~/.bashrc` or `~/.zshrc`):

```bash
alias shellformation='/path/to/shellformation-microvm/shellformation.sh'
```

The default config expects a local llama.cpp server. Start one with:

```bash
llama-server -m model.gguf --host 0.0.0.0 --port 8080
```

To use a different provider, edit `examples/opencode.cloud-init.yaml` and rebuild the image (see Rebuild below).

## Usage

Build an image once from a cloud-init file, from anywhere the file lives on disk. It persists and is reused by every later run:

```bash
shellformation build -f <name>.cloud-init.yaml
```

Then, from everywhere, `run` mounts whatever directory you're in:

```bash
cd ~/Projects/my-app
shellformation run <image>                              # boot the named image, mount $PWD at the same path, run its entrypoint, destroy on exit
shellformation run <image> -v ~/datasets:/data          # also mount an extra host folder, read-write
shellformation run <image> -v ~/.ssh:/home/dev/.ssh:ro  # :ro mounts read-only
shellformation run <image> -e MY_API_KEY=secret         # set an extra env var for this invocation
shellformation run <image> ls -la                       # run an arbitrary command instead of the entrypoint
shellformation build -f <name>.cloud-init.yaml [-t <image>]  # build a named image, tag defaults to the file's basename
shellformation images                             # list built images
shellformation rmi <image>                        # remove a built image
shellformation list                               # show running VMs (alias: ps)
shellformation ssh <id>                           # SSH into a running VM
shellformation stop <id>                          # stop a specific VM
shellformation stop --all                         # stop all VMs
shellformation --help                             # show help
```

For example, from the repo root, building and running the shipped OpenCode config:

```bash
shellformation build -f examples/opencode.cloud-init.yaml
shellformation run opencode
```

Provisioning comes from a cloud-init file, and its name must end in `.cloud-init.yaml` (the example above builds the `opencode` image from `opencode.cloud-init.yaml`). Multiple images can coexist, each built and run under its own name. Two more examples ship the same way: `examples/pi.cloud-init.yaml` and `examples/claude-code.cloud-init.yaml`.

`run <image>` execs `cmd` if one is given, replacing the image's own entrypoint entirely. With no `cmd`, it execs the image's `/etc/shellformation/entrypoint` if the cloud-init file baked one in (a `write_files` entry, see `examples/opencode.cloud-init.yaml`), else drops into a login shell. Each invocation gets its own isolated VM; multiple instances run concurrently.

## Configuration

### VM resources

Defaults are 2 GB RAM, 2 CPUs, and 10 GB disk. Override per invocation with environment variables:

```bash
SHELLFORMATION_RAM=4G SHELLFORMATION_CPUS=4 SHELLFORMATION_DISK_SIZE=20G shellformation run opencode
```

To change defaults permanently, edit the values at the top of `shellformation.sh`.

### Shared directories

Your current working directory is always mounted read-write into the VM, at the identical absolute path rather than remapped under the guest user's home. A workload may embed or print its working path, so keeping it identical avoids that path looking wrong from inside the guest. Add extra folders per invocation with `-v`/`--volume <host>:<guest>[:ro]`, repeatable.

### Environment variables

Set extra environment variables for a single invocation with `-e`/`--env KEY=VALUE`, repeatable. Visible to both the entrypoint and to a `cmd` you pass instead of it.

### Data location

Images, running-instance state, and the SSH key are kept in `~/.shellformation`. Override with `SHELLFORMATION_DATA=<path>` to use a different location, e.g. to isolate a test run from your everyday images.

## Rebuild

Remove the image, then build it again:

```bash
shellformation rmi <image>
shellformation build -f <name>.cloud-init.yaml [-t <image>]
```

## Maintenance

```bash
make nuke          # delete ~/.shellformation entirely (images, instance state, VM key)
make nuke-images   # delete only the images folder, keeping configs and the VM key
make test          # run the end-to-end release check, isolated from ~/.shellformation
```

## Disclaimer

This project is not affiliated with or endorsed by any third-party tool referenced in its example configs.
