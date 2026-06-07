#!/usr/bin/env bash
# Usage: opencode [build|list|stop|ssh|--help]
# Add the directory containing this script to your $PATH.

set -euo pipefail

OC_DATA="$HOME/.opencode-config"
OC_RAM="${OC_RAM:-2G}"
OC_CPUS="${OC_CPUS:-2}"
OC_USER="dev"
OC_DISK_SIZE="${OC_DISK_SIZE:-10G}"
OC_IMG="$OC_DATA/images/opencode.qcow2"
OC_INST="$OC_DATA/instances"
OC_ENV=(
    "OPENCODE_ENABLE_EXA=true" # Enables Exa websearch, disabled for custom providers by default
)
OC_SHARES=(
    "$OC_DATA/opencode:/home/$OC_USER/.config/opencode:occonfig"
)

OC_ARCH="$(uname -m)"
case "$OC_ARCH" in
    x86_64|amd64)
        OC_QEMU="qemu-system-x86_64"
        OC_ARCH_TAG="amd64"
        OC_CONSOLE="ttyS0"
        OC_ACCEL=(-cpu host)
        [[ -e /dev/kvm ]] && OC_ACCEL+=(-enable-kvm)
        OC_MACHINE=(-machine microvm,rtc=on)  # rtc=on: correct clock at build
        OC_VIRTIO_TRANSPORT="device"  # virtio-mmio: microvm has no PCI
        ;;
    aarch64|arm64)
        OC_QEMU="qemu-system-aarch64"
        OC_ARCH_TAG="arm64"
        OC_CONSOLE="ttyAMA0"
        OC_MACHINE=(-machine virt)  # virtio-pci is virt's native transport
        OC_VIRTIO_TRANSPORT="pci"  # virtio-pci transport
        if [[ "$(uname -s)" == "Darwin" ]]; then
            OC_ACCEL=(-accel hvf -cpu host)
        elif [[ -e /dev/kvm ]]; then
            OC_ACCEL=(-enable-kvm -cpu host)
        else
            OC_ACCEL=(-accel tcg -cpu cortex-a72)
        fi
        ;;
    *)
        echo "Unsupported architecture: $OC_ARCH" >&2
        exit 1
        ;;
esac

# Strict seccomp filter, Linux only (see "What the seccomp filter blocks" in docs/qemu-machines-and-boot.md)
OC_SANDBOX=()
[[ "$(uname -s)" == "Linux" ]] && OC_SANDBOX=(-sandbox on,obsolete=deny,elevateprivileges=deny,spawn=deny,resourcecontrol=deny)
OC_IMG_BASE="https://cloud-images.ubuntu.com/noble/current"
OC_IMG_URL="$OC_IMG_BASE/noble-server-cloudimg-$OC_ARCH_TAG.img"
OC_KERNEL_URL="$OC_IMG_BASE/unpacked/noble-server-cloudimg-$OC_ARCH_TAG-vmlinuz-generic"
OC_INITRD_URL="$OC_IMG_BASE/unpacked/noble-server-cloudimg-$OC_ARCH_TAG-initrd-generic"
OC_SUMS_URL="$OC_IMG_BASE/SHA256SUMS"                    # covers the .img
OC_UNPACKED_SUMS_URL="$OC_IMG_BASE/unpacked/SHA256SUMS"  # covers kernel and initrd
OC_KERNEL="$OC_DATA/images/${OC_KERNEL_URL##*/}"
OC_INITRD="$OC_DATA/images/${OC_INITRD_URL##*/}"
OC_APPEND="root=LABEL=cloudimg-rootfs ro console=$OC_CONSOLE"

oc_reset_term() { reset 2>/dev/null || true; }

oc_fetch_verified() {
    local url="$1" dest="$2" sums="$3" name expected actual
    name="$(basename "$dest")"
    [[ -f "$dest" ]] || curl -fL -o "$dest" --progress-bar "$url"
    expected="$(curl -fsSL "$sums" | awk -v n="$name" '$2 == n || $2 == "*"n {print $1; exit}')"
    [[ -n "$expected" ]] || { echo "No checksum published for $name" >&2; exit 1; }
    actual="$(shasum -a 256 "$dest" | awk '{print $1}')"
    [[ "$expected" == "$actual" ]] || { echo "Checksum mismatch for $name (corrupt download), removing" >&2; rm -f "$dest"; exit 1; }
}

oc_ssh() {
    ssh -p "$oc_port" -i "$OC_DATA/vm_key" \
        -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
        -o "SetEnv TERM=xterm-256color" \
        "$@"
}

oc_stop() {
    local f="$1" name pid port dir
    name="$(basename "$f" .state)"
    IFS=$'\t' read -r pid port dir < "$f" 2>/dev/null || { rm -f "$f"; echo "Cleaned stale $name"; return; }
    if ! kill -0 "$pid" 2>/dev/null; then rm -f "$f"; echo "Cleaned stale $name (pid $pid gone)"; return; fi
    kill "$pid" 2>/dev/null || { rm -f "$f"; echo "Error stopping $name (signal failed)" >&2; return 1; }
    printf "Stopping %s" "$name"
    local i=0; while kill -0 "$pid" 2>/dev/null && (( ++i < 30 )); do printf "."; sleep 1; done
    kill -0 "$pid" 2>/dev/null && kill -9 "$pid" 2>/dev/null
    rm -f "$f"; echo " done"
}

cmd_build() {
    mkdir -p "$(dirname "$OC_IMG")"
    local src="$OC_DATA/images/${OC_IMG_URL##*/}"
    [[ -f "$OC_IMG" ]] && { echo "$OC_IMG exists, delete it to rebuild."; exit 1; }
    [[ -f "$OC_DATA/vm_key" ]] || ssh-keygen -t ed25519 -f "$OC_DATA/vm_key" -N "" -C "opencode-vm" -q

    echo "Fetching and verifying boot artifacts..."
    oc_fetch_verified "$OC_IMG_URL" "$src" "$OC_SUMS_URL"
    oc_fetch_verified "$OC_KERNEL_URL" "$OC_KERNEL" "$OC_UNPACKED_SUMS_URL"
    oc_fetch_verified "$OC_INITRD_URL" "$OC_INITRD" "$OC_UNPACKED_SUMS_URL"

    cp "$src" "$OC_IMG"
    qemu-img resize "$OC_IMG" "$OC_DISK_SIZE" 2>/dev/null

    local tmpdir key port http_pid="" now qemu_status=0
    tmpdir=$(mktemp -d)
    trap 'oc_reset_term; kill "${http_pid:-}" 2>/dev/null; wait "${http_pid:-}" 2>/dev/null || true; rm -rf "$tmpdir"' RETURN
    key=$(cat "$OC_DATA/vm_key.pub")
    now=$(date +%s)

    echo "instance-id: opencode-vm" > "$tmpdir/meta-data"

    # Platform layer: set the epoch clock early, mask absent-hardware daemons (see Provisioning and Guest attack surface in docs/guest.md).
    # bootcmd not runcmd: a vendor-data runcmd loses to user-data's in cloud-init's merge.
    cat > "$tmpdir/vendor-data" <<VENDOR
#cloud-config
bootcmd:
  - sh -c '[ "\$(date +%s)" -lt $now ] && date -s @$now || true'
  - [ systemctl, mask, ModemManager.service, multipathd.service ]
VENDOR
    cat > "$tmpdir/user-data" <<CLOUD
#cloud-config
users:
  - name: $OC_USER
    sudo: ALL=(ALL) NOPASSWD:ALL
    shell: /bin/bash
    ssh_authorized_keys:
      - $key
package_update: true
packages: [curl, git, build-essential, openssh-server, qemu-guest-agent]
runcmd:
  - su - $OC_USER -c 'curl -fsSL https://opencode.ai/install | bash'
$(for share in "${OC_SHARES[@]}"; do
    IFS=':' read -r _ gp tag <<< "$share"
    printf '  - mkdir -p %s\n' "$gp"
    printf "  - echo '%s %s 9p trans=virtio,version=9p2000.L,rw,nofail,_netdev 0 0' >> /etc/fstab\n" "$tag" "$gp"
done)
  - chown -R $OC_USER:$OC_USER /home/$OC_USER
power_state:
  mode: poweroff
  condition: true
CLOUD

    port=$(python3 -c "import socket; s=socket.socket(); s.bind(('',0)); print(s.getsockname()[1]); s.close()")
    python3 -m http.server "$port" --directory "$tmpdir" --bind 0.0.0.0 &>/dev/null &
    http_pid=$!

    echo "Provisioning VM (a few minutes)..."
    # seed URL on the kernel cmdline (microvm has no SMBIOS)
    "$OC_QEMU" "${OC_SANDBOX[@]+"${OC_SANDBOX[@]}"}" "${OC_MACHINE[@]}" "${OC_ACCEL[@]}" -m "$OC_RAM" -smp "$OC_CPUS" \
        -kernel "$OC_KERNEL" -initrd "$OC_INITRD" \
        -append "$OC_APPEND ds=nocloud-net;s=http://10.0.2.2:${port}/" \
        -drive "file=$OC_IMG,format=qcow2,if=none,id=disk" \
        -device "virtio-blk-$OC_VIRTIO_TRANSPORT,drive=disk" \
        -device "virtio-net-$OC_VIRTIO_TRANSPORT,netdev=net0" -netdev user,id=net0 \
        -nographic || qemu_status=$?  # $? is the last command's exit code: clean poweroff is 0, non-zero means QEMU failed
    (( qemu_status == 0 )) || { echo "Build VM exited abnormally (status $qemu_status), see QEMU output above." >&2; exit "$qemu_status"; }
    echo "Done, $OC_IMG ready."
}

cmd_list() {
    printf "%-14s %-7s %-6s %s\n" "INSTANCE" "PID" "PORT" "DIRECTORY"
    for f in "$OC_INST"/*.state; do
        [[ -f "$f" ]] || continue
        IFS=$'\t' read -r pid port dir < "$f"
        kill -0 "$pid" 2>/dev/null || { rm -f "$f"; continue; }
        printf "%-14s %-7s %-6s %s\n" "$(basename "$f" .state)" "$pid" "$port" "$dir"
    done
}

cmd_stop() {
    if [[ "${1:-}" == "--all" ]]; then
        for f in "$OC_INST"/*.state; do
            [[ -f "$f" ]] || continue
            oc_stop "$f"
        done
        return
    fi
    [[ -n "${1:-}" ]] || { echo "Usage: opencode stop <instance-id|--all>" >&2; exit 1; }
    local f="$OC_INST/${1}.state"
    [[ -f "$f" ]] || { echo "Unknown instance: $1" >&2; exit 1; }
    oc_stop "$f"
}

cmd_ssh() {
    [[ -n "${1:-}" ]] || { echo "Usage: opencode ssh <instance-id>" >&2; exit 1; }
    local f="$OC_INST/${1}.state"
    [[ -f "$f" ]] || { echo "Unknown instance: $1" >&2; exit 1; }
    local pid oc_port dir
    IFS=$'\t' read -r pid oc_port dir < "$f"
    kill -0 "$pid" 2>/dev/null || { rm -f "$f"; echo "Instance $1 is not running" >&2; exit 1; }
    shift
    oc_ssh -tt "$OC_USER@localhost" "$@"
}

cmd_run() {
    if [[ ! -f "$OC_IMG" ]]; then
        echo "No base image found, building one now..."
        cmd_build
    fi

    local oc_cfg="$OC_DATA/opencode"
    if [[ ! -f "$oc_cfg/opencode.jsonc" ]]; then
        mkdir -p "$oc_cfg"
        cat > "$oc_cfg/opencode.jsonc" <<'JSONC'
{
  "$schema": "https://opencode.ai/config.json",
  "model": "llama-cpp/default",
  "default_agent": "plan",
  "share": "disabled",
  "permission": {
    "*": "ask",
    "*.env": "deny",
    "*.env.*": "deny",
    "question": "allow"
  },
  "provider": {
    "llama-cpp": {
      "npm": "@ai-sdk/openai-compatible",
      "name": "llama.cpp",
      "options": {
        // Host IP from inside QEMU user networking. Adjust if llama.cpp runs elsewhere on LAN
        "baseURL": "http://10.0.2.2:8080/v1"
      },
      "models": {
        "default": {
          "name": "LLAMA SERVER"
        }
      }
    }
  }
}
JSONC
        echo "Installed default config to $oc_cfg/opencode.jsonc"
    fi

    if [[ ! -f "$oc_cfg/tui.jsonc" ]]; then
        mkdir -p "$oc_cfg"
        cat > "$oc_cfg/tui.jsonc" <<'JSONC'
{
  "$schema": "https://opencode.ai/tui.json",
  "theme": "opencode",
  "keybinds": {
    "leader": "ctrl+x"
  },
  "scroll_speed": 3,
  "scroll_acceleration": {
    "enabled": true
  },
  "diff_style": "auto",
  "mouse": true
}
JSONC
        echo "Installed default config to $oc_cfg/tui.jsonc"
    fi

    local id="oc-$(od -An -tx1 -N4 /dev/urandom | tr -d ' \n')"
    local sf="$OC_INST/${id}.state"
    local guest="/home/$OC_USER${PWD#$HOME}"
    mkdir -p "$OC_INST"

    oc_port=$(python3 -c "import socket; s=socket.socket(); s.bind(('',0)); print(s.getsockname()[1]); s.close()")

    # explicit fsdev+device so the transport follows the board (-virtfs is PCI-only)
    local fs=(-fsdev "local,id=fs-work,path=$PWD,security_model=mapped-xattr"
              -device "virtio-9p-$OC_VIRTIO_TRANSPORT,fsdev=fs-work,mount_tag=work")
    local i=0
    for share in "${OC_SHARES[@]}"; do
        IFS=':' read -r hp gp tag <<< "$share"
        [[ -d "$hp" ]] || mkdir -p "$hp"
        fs+=(-fsdev "local,id=fs$i,path=$hp,security_model=mapped-xattr"
             -device "virtio-9p-$OC_VIRTIO_TRANSPORT,fsdev=fs$i,mount_tag=$tag")
        ((++i))
    done

    # backgrounded by the shell, not -daemonize, which forks under spawn=deny (see "What the seccomp filter blocks" in docs/qemu-machines-and-boot.md)
    local qemu_log; qemu_log=$(mktemp)
    "$OC_QEMU" "${OC_SANDBOX[@]+"${OC_SANDBOX[@]}"}" "${OC_MACHINE[@]}" "${OC_ACCEL[@]}" -m "$OC_RAM" -smp "$OC_CPUS" -snapshot \
        -kernel "$OC_KERNEL" -initrd "$OC_INITRD" -append "$OC_APPEND" \
        -drive "file=$OC_IMG,format=qcow2,if=none,id=disk" \
        -device "virtio-blk-$OC_VIRTIO_TRANSPORT,drive=disk" \
        -device "virtio-net-$OC_VIRTIO_TRANSPORT,netdev=net0" \
        -netdev "user,id=net0,hostfwd=tcp::${oc_port}-:22" \
        -display none -serial none \
        -device "virtio-balloon-$OC_VIRTIO_TRANSPORT" "${fs[@]}" &>"$qemu_log" &
    local qemu_pid=$!  # $! is the PID of the last backgrounded command, here the QEMU above

    printf "%s\t%s\t%s\n" "$qemu_pid" "$oc_port" "$PWD" > "$sf"

    trap 'oc_reset_term; oc_stop "'"$sf"'"' EXIT

    printf "Starting VM [$id]"
    until oc_ssh -o ConnectTimeout=1 -o BatchMode=yes "$OC_USER@localhost" true 2>/dev/null; do
        kill -0 "$qemu_pid" 2>/dev/null || { echo; echo "QEMU exited before SSH was reachable:" >&2; cat "$qemu_log" >&2; rm -f "$qemu_log"; exit 1; }
        printf "."; sleep 1
    done
    rm -f "$qemu_log"
    echo " ready"

    oc_ssh "$OC_USER@localhost" \
        "sudo mkdir -p '$guest' && sudo mount -t 9p -o trans=virtio,version=9p2000.L work '$guest' && sudo chown $OC_USER:$OC_USER '$guest'"

    local env_prefix=""
    for _e in "${OC_ENV[@]+"${OC_ENV[@]}"}"; do env_prefix+="$_e "; done
    oc_ssh -tt "$OC_USER@localhost" "cd '$guest'; ${env_prefix}exec \$HOME/.opencode/bin/opencode$(printf ' %q' "$@")" || true

    trap - EXIT
    oc_reset_term
    oc_stop "$sf"
}

for _cmd in "$OC_QEMU" qemu-img ssh ssh-keygen python3 curl shasum; do
    command -v "$_cmd" &>/dev/null || { echo "Missing required tool: $_cmd" >&2; exit 1; }
done

case "${1:-}" in
    --help|-h)
        cat <<'EOF'
Usage: opencode [command]

  (no args)     Boot a VM, mount $PWD, run OpenCode CLI, destroy on exit
  build         Build the base VM image (runs automatically on first use)
  list          List running VM instances
  ssh <id>      SSH into a running VM (use 'list' to find the id)
  stop <id>     Stop a running VM (use 'list' to find the id)
  stop --all    Stop all running VMs
  --help        Show this help

Any other arguments are forwarded to OpenCode inside the VM.
Each invocation gets its own isolated VM.
Override defaults with environment variables: OC_RAM, OC_CPUS, OC_DISK_SIZE.
EOF
        ;;
    build)      cmd_build ;;
    list)       cmd_list ;;
    ssh)        shift; cmd_ssh "$@" ;;
    stop)       shift; cmd_stop "$@" ;;
    "")         cmd_run ;;
    *)          echo "Forwarding to OpenCode inside VM: $*"
                cmd_run "$@" ;;
esac
