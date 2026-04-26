# OpenCode VM

Ephemeral QEMU VM for [OpenCode](https://opencode.ai) CLI, connecting to llama.cpp on the host. Boots read-only — all disk changes discarded on shutdown. Code lives in host-mounted folders.

## Prerequisites

**Linux:** `sudo apt install qemu-system-x86 qemu-utils`

**macOS:** `brew install qemu`

## Setup

```bash
# Build the base image (one-time, ~5 min)
source opencode.sh
opencode build

# Add to your .bashrc / .zshrc
echo 'source /path/to/opencode.sh' >> ~/.bashrc
```

## Use

```bash
cd ~/Projects/my-app
opencode              # boots a VM, mounts $PWD, opens CLI, destroys VM on exit
opencode --help       # show available commands
```

Multiple instances run concurrently — each `opencode` invocation gets its own isolated VM:

```bash
# Terminal 1                    # Terminal 2
cd ~/Projects/app-a             cd ~/Projects/app-b
opencode                        opencode        # independent VM

opencode list                   # show all running VMs
opencode stop                   # pick and stop an orphaned VM
opencode stop --all             # stop everything
```

## Configure

Edit the `_OC_*` variables at the top of `opencode.sh` for VM resources and shared folders.

### llama.cpp

Start your llama.cpp server on the host (or anywhere on your LAN):

```bash
llama-server -m model.gguf --host 0.0.0.0 --port 8080
```

On first run, `opencode` copies `opencode.jsonc` from this repo into `~/.opencode-config/opencode/`, which is mounted into the VM. The default config points at `http://10.0.2.2:8080` — the host IP as seen from inside the VM.

To customize, edit `~/.opencode-config/opencode/opencode.jsonc`:

- **Different host/port:** change `baseURL` (use `10.0.2.2` for the VM host, or a LAN IP for another machine)
- **Context/output limits:** adjust `limit.context` and `limit.output` to match your model (optional)
- **Multiple models:** add entries under `provider.llama-cpp.models` and switch with `model`

## Rebuild

```bash
rm base.qcow2 && opencode build
```
