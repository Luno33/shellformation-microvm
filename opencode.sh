#!/usr/bin/env bash
# Source in .bashrc/.zshrc:  source /path/to/opencode.sh
# Functions: opencode [args], opencode-vm-build, opencode-vm-stop

_OC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
_OC_RAM="2G"
_OC_CPUS="2"
_OC_SSH_PORT="2222"
_OC_USER="dev"
_OC_DISK_SIZE="10G"
_OC_SHARES=(
    "$HOME/.opencode-config/opencode:/home/$_OC_USER/.config/opencode:occonfig"
)

# Arch detection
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
    ssh -p "$_OC_SSH_PORT" -i "$_OC_DIR/vm_key" \
        -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
        "$@"
}

opencode-vm-build() {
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
    cat > "$tmpdir/user-data" <<EOF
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
EOF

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
}

opencode-vm-stop() {
    local pid
    pid=$(cat "$_OC_DIR/vm.pid" 2>/dev/null) || { echo "No VM running."; return 0; }
    kill -0 "$pid" 2>/dev/null || { rm -f "$_OC_DIR/vm.pid"; echo "No VM running."; return 0; }
    echo "Stopping VM..."
    _oc_ssh -o BatchMode=yes "$_OC_USER@localhost" 'sudo poweroff' 2>/dev/null || true
    local i=0; while kill -0 "$pid" 2>/dev/null && (( ++i < 30 )); do sleep 1; done
    kill -0 "$pid" 2>/dev/null && kill "$pid"
    rm -f "$_OC_DIR/vm.pid"
    echo "Stopped"
}

opencode() {
    [[ -f "$_OC_DIR/base.qcow2" ]] || { echo "Run opencode-vm-build first."; return 1; }

    local oc_cfg="$HOME/.opencode-config/opencode"
    if [[ ! -f "$oc_cfg/opencode.jsonc" ]]; then
        echo "Installing default opencode.jsonc → $oc_cfg/"
        mkdir -p "$oc_cfg"
        cp "$_OC_DIR/opencode.jsonc" "$oc_cfg/opencode.jsonc"
    fi

    local guest_work="/home/$_OC_USER${PWD#$HOME}"

    local pid
    pid=$(cat "$_OC_DIR/vm.pid" 2>/dev/null)
    if ! kill -0 "$pid" 2>/dev/null; then
        local fs=(-virtfs "local,path=$PWD,mount_tag=work,security_model=mapped-xattr,id=fs-work")
        for i in "${!_OC_SHARES[@]}"; do
            IFS=':' read -r hp gp tag <<< "${_OC_SHARES[$i]}"
            [[ -d "$hp" ]] || mkdir -p "$hp"
            fs+=(-virtfs "local,path=$hp,mount_tag=$tag,security_model=mapped-xattr,id=fs$i")
        done

        "$_OC_QEMU" "${_OC_QEMU_ARGS[@]}" -m "$_OC_RAM" -smp "$_OC_CPUS" -snapshot \
            -drive "file=$_OC_DIR/base.qcow2,format=qcow2,if=virtio" \
            -device virtio-net-pci,netdev=net0 \
            -netdev "user,id=net0,hostfwd=tcp::${_OC_SSH_PORT}-:22" \
            -display none -serial none -daemonize \
            -pidfile "$_OC_DIR/vm.pid" -device virtio-balloon "${fs[@]}"

        printf "Starting VM"
        until _oc_ssh -o ConnectTimeout=1 -o BatchMode=yes "$_OC_USER@localhost" true 2>/dev/null; do
            printf "."; sleep 1
        done
        echo " ready"

        _oc_ssh "$_OC_USER@localhost" \
            "sudo mkdir -p '$guest_work' && sudo mount -t 9p -o trans=virtio,version=9p2000.L work '$guest_work' && sudo chown $_OC_USER:$_OC_USER '$guest_work'"
    fi

    _oc_ssh -t "$_OC_USER@localhost" "cd '$guest_work'; exec \$HOME/.opencode/bin/opencode$(printf ' %q' "$@")"

    opencode-vm-stop
}
