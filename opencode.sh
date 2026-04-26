#!/usr/bin/env bash
# Source in .bashrc/.zshrc:  source /path/to/opencode.sh
# Usage: opencode [build|list|stop|--help]

_OC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
_OC_RAM="2G"
_OC_CPUS="2"
_OC_USER="dev"
_OC_DISK_SIZE="10G"
_OC_INST="$_OC_DIR/instances"
_OC_SHARES=(
    "$HOME/.opencode-config/opencode:/home/$_OC_USER/.config/opencode:occonfig"
)

_OC_ARCH="$(uname -m)"
case "$_OC_ARCH" in
    x86_64|amd64)
        _OC_QEMU="qemu-system-x86_64"
        _OC_IMG_URL="https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img"
        _OC_QEMU_ARGS=(-cpu host)
        [[ -e /dev/kvm ]] && _OC_QEMU_ARGS+=(-enable-kvm)
        ;;
    aarch64|arm64)
        _OC_QEMU="qemu-system-aarch64"
        _OC_IMG_URL="https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-arm64.img"
        _OC_QEMU_ARGS=(-machine virt)
        if [[ "$(uname -s)" == "Darwin" ]]; then
            _OC_QEMU_ARGS+=(-accel hvf -cpu host)
        elif [[ -e /dev/kvm ]]; then
            _OC_QEMU_ARGS+=(-enable-kvm -cpu host)
        else
            _OC_QEMU_ARGS+=(-accel tcg -cpu cortex-a72)
        fi
        for _p in /opt/homebrew/share/qemu/edk2-aarch64-code.fd \
                   /usr/share/AAVMF/AAVMF_CODE.fd \
                   /usr/share/qemu-efi-aarch64/QEMU_EFI.fd; do
            [[ -f "$_p" ]] && { _OC_QEMU_ARGS+=(-bios "$_p"); break; }
        done
        ;;
esac

_oc_ssh() {
    ssh -p "$_oc_port" -i "$_OC_DIR/vm_key" \
        -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
        "$@"
}

_oc_stop() {
    local f="$1" pid port dir
    IFS=$'\t' read -r pid port dir < "$f" 2>/dev/null || { rm -f "$f"; return; }
    if kill -0 "$pid" 2>/dev/null; then
        _oc_port="$port" _oc_ssh -o BatchMode=yes "$_OC_USER@localhost" 'sudo poweroff' 2>/dev/null || true
        local i=0; while kill -0 "$pid" 2>/dev/null && (( ++i < 30 )); do sleep 1; done
        kill -0 "$pid" 2>/dev/null && kill "$pid"
    fi
    rm -f "$f"
}

opencode() {
    case "${1:-}" in
    --help|-h)
        cat <<'EOF'
Usage: opencode [command]

  (no args)     Boot a VM, mount $PWD, run OpenCode CLI, destroy on exit
  build         Build the base VM image (one-time setup)
  list          List running VM instances
  stop          Pick and stop an orphaned VM
  stop --all    Stop all running VMs
  --help        Show this help

Each invocation gets its own isolated VM. Configure _OC_* variables in opencode.sh.
EOF
        return ;;

    build)
        local img="$_OC_DIR/${_OC_IMG_URL##*/}"
        [[ -f "$_OC_DIR/base.qcow2" ]] && { echo "base.qcow2 exists — delete it to rebuild."; return 1; }
        [[ -f "$_OC_DIR/vm_key" ]] || ssh-keygen -t ed25519 -f "$_OC_DIR/vm_key" -N "" -C "opencode-vm" -q
        [[ -f "$img" ]] || { echo "Downloading cloud image..."; curl -L -o "$img" --progress-bar "$_OC_IMG_URL"; }

        cp "$img" "$_OC_DIR/base.qcow2"
        qemu-img resize "$_OC_DIR/base.qcow2" "$_OC_DISK_SIZE" 2>/dev/null

        local tmpdir key port http_pid
        tmpdir=$(mktemp -d)
        trap 'rm -rf "$tmpdir"' RETURN
        key=$(cat "$_OC_DIR/vm_key.pub")

        cat > "$tmpdir/meta-data" <<< "instance-id: opencode-vm"
        cat > "$tmpdir/user-data" <<CLOUD
#cloud-config
users:
  - name: $_OC_USER
    sudo: ALL=(ALL) NOPASSWD:ALL
    shell: /bin/bash
    ssh_authorized_keys:
      - $key
package_update: true
packages: [curl, git, build-essential, openssh-server, qemu-guest-agent]
runcmd:
  - su - $_OC_USER -c 'curl -fsSL https://opencode.ai/install | bash'
$(for share in "${_OC_SHARES[@]}"; do
    IFS=':' read -r _ gp tag <<< "$share"
    printf '  - mkdir -p %s\n' "$gp"
    printf "  - echo '%s %s 9p trans=virtio,version=9p2000.L,rw,nofail,_netdev 0 0' >> /etc/fstab\n" "$tag" "$gp"
done)
  - chown -R $_OC_USER:$_OC_USER /home/$_OC_USER
power_state:
  mode: poweroff
  condition: true
CLOUD

        port=$(python3 -c "import socket; s=socket.socket(); s.bind(('',0)); print(s.getsockname()[1]); s.close()")
        python3 -m http.server "$port" --directory "$tmpdir" --bind 0.0.0.0 &>/dev/null &
        http_pid=$!
        trap 'kill "$http_pid" 2>/dev/null; wait "$http_pid" 2>/dev/null; rm -rf "$tmpdir"' RETURN

        echo "Provisioning VM (a few minutes)..."
        "$_OC_QEMU" "${_OC_QEMU_ARGS[@]}" -m "$_OC_RAM" -smp "$_OC_CPUS" \
            -drive "file=$_OC_DIR/base.qcow2,format=qcow2,if=virtio" \
            -smbios "type=1,serial=ds=nocloud-net;s=http://10.0.2.2:${port}/" \
            -device virtio-net-pci,netdev=net0 -netdev user,id=net0 \
            -nographic
        echo "Done — base.qcow2 ready."
        ;;

    list)
        printf "%-14s %-7s %-6s %s\n" "INSTANCE" "PID" "PORT" "DIRECTORY"
        for f in "$_OC_INST"/*.state; do
            [[ -f "$f" ]] || continue
            IFS=$'\t' read -r pid port dir < "$f"
            kill -0 "$pid" 2>/dev/null || { rm -f "$f"; continue; }
            printf "%-14s %-7s %-6s %s\n" "$(basename "$f" .state)" "$pid" "$port" "$dir"
        done
        ;;

    stop)
        if [[ "${2:-}" == "--all" ]]; then
            for f in "$_OC_INST"/*.state; do
                [[ -f "$f" ]] || continue
                echo "Stopping $(basename "$f" .state)..."
                _oc_stop "$f"
            done
            return
        fi

        local -a ids=() files=()
        for f in "$_OC_INST"/*.state; do
            [[ -f "$f" ]] || continue
            IFS=$'\t' read -r pid _ dir < "$f"
            kill -0 "$pid" 2>/dev/null || { rm -f "$f"; continue; }
            ids+=("$(basename "$f" .state)  pid=$pid  $dir")
            files+=("$f")
        done

        if (( ${#ids[@]} == 0 )); then
            echo "No orphaned VMs."
        else
            echo "Running VMs:"
            for i in "${!ids[@]}"; do printf "  %d) %s\n" "$((i+1))" "${ids[$i]}"; done
            printf "Stop which? [1-%d, or q to cancel]: " "${#ids[@]}"
            local choice; read -r choice
            if [[ "$choice" =~ ^[0-9]+$ ]] && (( choice >= 1 && choice <= ${#ids[@]} )); then
                _oc_stop "${files[$((choice-1))]}"
            else
                echo "Cancelled."
            fi
        fi
        ;;

    *)
        [[ -f "$_OC_DIR/base.qcow2" ]] || { echo "Run 'opencode build' first."; return 1; }

        local oc_cfg="$HOME/.opencode-config/opencode"
        if [[ ! -f "$oc_cfg/opencode.jsonc" ]]; then
            mkdir -p "$oc_cfg"
            cp "$_OC_DIR/opencode.jsonc" "$oc_cfg/opencode.jsonc"
            echo "Copied default config to $oc_cfg/opencode.jsonc"
        fi

        local id="oc-$(od -An -tx1 -N4 /dev/urandom | tr -d ' \n')"
        local sf="$_OC_INST/${id}.state"
        local guest="/home/$_OC_USER${PWD#$HOME}"
        mkdir -p "$_OC_INST"

        _oc_port=$(python3 -c "import socket; s=socket.socket(); s.bind(('',0)); print(s.getsockname()[1]); s.close()")

        local fs=(-virtfs "local,path=$PWD,mount_tag=work,security_model=mapped-xattr,id=fs-work")
        for i in "${!_OC_SHARES[@]}"; do
            IFS=':' read -r hp gp tag <<< "${_OC_SHARES[$i]}"
            [[ -d "$hp" ]] || mkdir -p "$hp"
            fs+=(-virtfs "local,path=$hp,mount_tag=$tag,security_model=mapped-xattr,id=fs$i")
        done

        local pf; pf=$(mktemp)
        "$_OC_QEMU" "${_OC_QEMU_ARGS[@]}" -m "$_OC_RAM" -smp "$_OC_CPUS" -snapshot \
            -drive "file=$_OC_DIR/base.qcow2,format=qcow2,if=virtio" \
            -device virtio-net-pci,netdev=net0 \
            -netdev "user,id=net0,hostfwd=tcp::${_oc_port}-:22" \
            -display none -serial none -daemonize \
            -pidfile "$pf" -device virtio-balloon "${fs[@]}"

        printf "%s\t%s\t%s\n" "$(cat "$pf")" "$_oc_port" "$PWD" > "$sf"
        rm -f "$pf"

        trap '_oc_stop "'"$sf"'"' EXIT

        printf "Starting VM [$id]"
        until _oc_ssh -o ConnectTimeout=1 -o BatchMode=yes "$_OC_USER@localhost" true 2>/dev/null; do
            printf "."; sleep 1
        done
        echo " ready"

        _oc_ssh "$_OC_USER@localhost" \
            "sudo mkdir -p '$guest' && sudo mount -t 9p -o trans=virtio,version=9p2000.L work '$guest' && sudo chown $_OC_USER:$_OC_USER '$guest'"

        _oc_ssh -t "$_OC_USER@localhost" "cd '$guest'; exec \$HOME/.opencode/bin/opencode$(printf ' %q' "$@")"

        trap - EXIT
        _oc_stop "$sf"
        ;;
    esac
}
