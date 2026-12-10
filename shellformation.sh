#!/usr/bin/env bash
# Usage: shellformation [build|images|rmi|run|list|ps|stop|ssh|--help]
# Add the directory containing this script to your $PATH.

set -euo pipefail

# As root, QEMU's file operations on shared folders would be root's.
[[ "$(id -u)" -ne 0 ]] || { echo "Don't run shellformation as root, run it as your own user." >&2; exit 1; }

SHELLFORMATION_DATA="${SHELLFORMATION_DATA:-$HOME/.shellformation}"
SHELLFORMATION_RAM="${SHELLFORMATION_RAM:-2G}"
SHELLFORMATION_CPUS="${SHELLFORMATION_CPUS:-2}"
guest_user="sandbox"
SHELLFORMATION_DISK_SIZE="${SHELLFORMATION_DISK_SIZE:-10G}"
SHELLFORMATION_BOOT_TIMEOUT="${SHELLFORMATION_BOOT_TIMEOUT:-120}"
images_dir="$SHELLFORMATION_DATA/images"
instances_dir="$SHELLFORMATION_DATA/instances"
keys_dir="$SHELLFORMATION_DATA/keys"

mkdir -p "$SHELLFORMATION_DATA"
chmod 700 "$SHELLFORMATION_DATA"  # owner-only: images can hold whatever a user's cloud-init baked in

arch="$(uname -m)"
case "$arch" in
    x86_64|amd64)
        qemu_bin="qemu-system-x86_64"
        architecture_tag="amd64"
        console="ttyS0"
        if [[ "$(uname -s)" == "Darwin" ]]; then
            acceleration=(-accel hvf -cpu host)
            tsc_append=" tsc_early_khz=$(( $(sysctl -n machdep.tsc.frequency) / 1000 ))"  # else Linux can't learn the CPU clock rate
        elif [[ -e /dev/kvm ]]; then
            acceleration=(-enable-kvm -cpu host)
        else
            acceleration=(-accel tcg -cpu qemu64)
        fi
        machine=(-machine microvm,rtc=on,pcie=on)  # rtc=on keeps the guest clock correct during build. pcie=on adds a PCI bus for the devices below
        virtio_transport="pci"  # PCI devices signal the CPU directly. With the default (mmio), about 1 boot in 35 froze in testing, see docs/knowledge/interrupts.md
        ;;
    aarch64|arm64)
        qemu_bin="qemu-system-aarch64"
        architecture_tag="arm64"
        console="ttyAMA0"
        machine=(-machine virt)  # virtio-pci is virt's native transport
        virtio_transport="pci"  # virtio-pci transport
        if [[ "$(uname -s)" == "Darwin" ]]; then
            acceleration=(-accel hvf -cpu host)
        elif [[ -e /dev/kvm ]]; then
            acceleration=(-enable-kvm -cpu host)
        else
            acceleration=(-accel tcg -cpu cortex-a72)
        fi
        ;;
    *)
        echo "Unsupported architecture: $arch" >&2
        exit 1
        ;;
esac
virtio_options="in_order=off"  # explicit, so a QEMU default flip can't expose CVE-2026-50626, which needs in-order queues

# Strict seccomp filter, Linux only.
sandbox=()
[[ "$(uname -s)" == "Linux" ]] && sandbox=(-sandbox on,obsolete=deny,elevateprivileges=deny,spawn=deny,resourcecontrol=deny)
img_base="https://cloud-images.ubuntu.com/noble/current"
img_url="$img_base/noble-server-cloudimg-$architecture_tag.img"
kernel_url="$img_base/unpacked/noble-server-cloudimg-$architecture_tag-vmlinuz-generic"
initrd_url="$img_base/unpacked/noble-server-cloudimg-$architecture_tag-initrd-generic"
sums_url="$img_base/SHA256SUMS"                    # covers the .img
unpacked_sums_url="$img_base/unpacked/SHA256SUMS"  # covers kernel and initrd
kernel_path="$images_dir/${kernel_url##*/}"
initrd_path="$images_dir/${initrd_url##*/}"
kernel_append="root=LABEL=cloudimg-rootfs ro console=$console${tsc_append:-}"
ubuntu_signing_fingerprint="D2EB44626FDDC30B513D5BB71A5D6C4C7DB87C81"  # "UEC Image Automatic Signing Key <cdimage@ubuntu.com>"

reset_term() {
    stty sane 2>/dev/null || true
    # Never moves the cursor: \0337 (save cursor) before 1049l, and around the scroll region reset
    printf '\0337\033[?1049l\033[?1000l\033[?1002l\033[?1003l\033[?1006l\033[?1004l\033[?2004l\033[?25h\033>\033[?7h\0337\033[r\0338\033(B\033[0m\r\n' 2>/dev/null || true
}

# Optional GPG (GNU Privacy Guard) signature check on Ubuntu's checksums, see docs/knowledge/supply-chain-verification.md
gpg_missing_warned=""
verify_sums_signature() {
    local sums="$1" tmp gnupg_home attempt actual
    if ! command -v gpg &>/dev/null; then
        [[ -n "$gpg_missing_warned" ]] || {
            echo "Warning: gpg is not installed, Ubuntu's checksums file is trusted without checking its signature (see docs/knowledge/supply-chain-verification.md). To use this check: install gpg, then 'rm \"$images_dir\"/noble-server-cloudimg-*.img \"$images_dir\"/*-vmlinuz-generic \"$images_dir\"/*-initrd-generic' and rebuild." >&2
            gpg_missing_warned=1
        }
        return 0
    fi
    tmp=$(mktemp -d); gnupg_home="$tmp/gnupg"; mkdir -m 700 "$gnupg_home"
    for attempt in 1 2; do
        curl -fsSL "https://keyserver.ubuntu.com/pks/lookup?op=get&options=mr&search=0x$ubuntu_signing_fingerprint" \
            | GNUPGHOME="$gnupg_home" gpg --batch --quiet --import - 2>/dev/null && break
        [[ "$attempt" -eq 2 ]] && { echo "Could not fetch the Ubuntu signing key from keyserver.ubuntu.com" >&2; rm -rf "$tmp"; exit 1; }
        sleep 1
    done
    actual="$(GNUPGHOME="$gnupg_home" gpg --with-colons --fingerprint 2>/dev/null | awk -F: '/^fpr:/ {print $10; exit}')"
    [[ "$actual" == "$ubuntu_signing_fingerprint" ]] || { echo "Unexpected Ubuntu signing key fingerprint: $actual" >&2; rm -rf "$tmp"; exit 1; }
    curl -fsSL -o "$tmp/SHA256SUMS" "$sums"
    curl -fsSL -o "$tmp/SHA256SUMS.gpg" "$sums.gpg"
    GNUPGHOME="$gnupg_home" gpg --batch --quiet --verify "$tmp/SHA256SUMS.gpg" "$tmp/SHA256SUMS" 2>/dev/null \
        || { echo "GPG signature check failed for $sums" >&2; rm -rf "$tmp"; exit 1; }
    rm -rf "$tmp"
}

fetch_verified() {
    local url="$1" dest="$2" sums="$3" name expected actual attempt
    name="$(basename "$dest")"
    expected="$(curl -fsSL "$sums" | awk -v n="$name" '$2 == n || $2 == "*"n {print $1; exit}')"
    [[ -n "$expected" ]] || { echo "No checksum published for $name" >&2; exit 1; }
    for attempt in 1 2; do
        [[ -f "$dest" ]] || curl -fL -o "$dest" --progress-bar "$url"
        actual="$(shasum -a 256 "$dest" | awk '{print $1}')"
        [[ "$expected" == "$actual" ]] && return 0
        echo "Checksum mismatch for $name (corrupt download), removing" >&2
        rm -f "$dest"
    done
    echo "Checksum mismatch for $name persisted after a retry, likely a network problem: run 'shellformation build' again" >&2
    exit 1
}

tag_from_config() {  # default tag: pi.cloud-init.yaml -> pi
    [[ "$1" == *.cloud-init.yaml ]] || { echo "Cloud-init file must be named *.cloud-init.yaml" >&2; exit 1; }
    basename "$1" .cloud-init.yaml
}

validate_tag() { [[ "$1" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "Bad image name: $1" >&2; exit 1; }; }

require_tools() { local t; for t in "$@"; do command -v "$t" &>/dev/null || { echo "Missing required tool: $t" >&2; exit 1; }; done; }

pick_free_port() { python3 -c "import socket; s=socket.socket(); s.bind(('',0)); print(s.getsockname()[1]); s.close()"; }

# Confirms our own server answers on port $1
seed_server_reachable() {
    python3 -c "
import urllib.request, time
for _ in range(10):
    try:
        with urllib.request.urlopen('http://127.0.0.1:$1/meta-data', timeout=1) as r:
            exit(0 if b'shellformation' in r.read() else 1)
    except Exception:
        time.sleep(0.1)
exit(1)
"
}

ssh_guest() {
    # Safe here, the port only reaches localhost and the key is fresh for this install.
    ssh -p "$guest_port" -i "$keys_dir/vm_key" \
        -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
        -o "SetEnv TERM=xterm-256color" \
        "$@"
}

stop_instance() {
    local f="$1" name pid port dir
    name="$(basename "$f" .state)"
    IFS=$'\t' read -r pid port dir 2>/dev/null < "$f" || { rm -f "$f"; echo "Cleaned stale $name"; return; }
    if ! kill -0 "$pid" 2>/dev/null; then rm -f "$f"; echo "Cleaned stale $name (pid $pid gone)"; return; fi
    kill "$pid" 2>/dev/null || { rm -f "$f"; echo "Error stopping $name (signal failed)" >&2; return 1; }
    printf "Stopping %s" "$name"
    local i=0; while kill -0 "$pid" 2>/dev/null && (( ++i < 30 )); do printf "."; sleep 1; done
    kill -0 "$pid" 2>/dev/null && kill -9 "$pid" 2>/dev/null
    rm -f "$f"; echo " done"
}

cmd_build() {
    require_tools "$qemu_bin" qemu-img ssh-keygen python3 curl shasum
    local user_config="" tag=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -f|--file) [[ -n "${2:-}" ]] || { echo "Option $1 needs a file path" >&2; exit 1; }; user_config="$2"; shift 2 ;;
            -t|--tag)  [[ -n "${2:-}" ]] || { echo "Option $1 needs a name" >&2; exit 1; }; tag="$2"; shift 2 ;;
            *) echo "Unknown build argument: $1" >&2; exit 1 ;;
        esac
    done
    [[ -n "$user_config" ]] || { echo "Usage: shellformation build -f <name>.cloud-init.yaml [-t <image>]" >&2; exit 1; }
    [[ -f "$user_config" ]] || { echo "No such file: $user_config" >&2; exit 1; }
    tag="${tag:-$(tag_from_config "$user_config")}"  # tag_from_config also enforces the *.cloud-init.yaml naming
    validate_tag "$tag"

    mkdir -p "$images_dir"
    local img="$images_dir/$tag.qcow2"
    local log="$images_dir/$tag.build.log"
    local src="$images_dir/${img_url##*/}"
    [[ -f "$img" ]] && { echo "$img exists, 'shellformation rmi $tag' to rebuild."; exit 1; }
    # Parallel-safe: generated privately, published with ln only if we're first to publish.
    mkdir -p "$keys_dir"
    if [[ ! -f "$keys_dir/vm_key" ]]; then
        local tmp_key; tmp_key=$(mktemp -u "$keys_dir/.vm_key.$$.XXXXXX")
        ssh-keygen -t ed25519 -f "$tmp_key" -N "" -C "shellformation" -q
        ln "$tmp_key" "$keys_dir/vm_key" 2>/dev/null && ln "$tmp_key.pub" "$keys_dir/vm_key.pub" 2>/dev/null
        rm -f "$tmp_key" "$tmp_key.pub"
    fi

    echo "Fetching and verifying boot artifacts..."
    verify_sums_signature "$sums_url"
    fetch_verified "$img_url" "$src" "$sums_url"
    verify_sums_signature "$unpacked_sums_url"
    fetch_verified "$kernel_url" "$kernel_path" "$unpacked_sums_url"
    fetch_verified "$initrd_url" "$initrd_path" "$unpacked_sums_url"

    local tmpdir key port http_pid="" now qemu_status=0 seed_attempt partial="$img.partial"  # renamed to $img only on success
    tmpdir=$(mktemp -d)
    trap 'reset_term; rm -rf "'"$tmpdir"'" "'"$partial"'"' EXIT  # values baked in: cmd_build's locals are gone when EXIT fires
    cp "$src" "$partial"
    qemu-img resize "$partial" "$SHELLFORMATION_DISK_SIZE" 2>/dev/null
    key=$(cat "$keys_dir/vm_key.pub")
    now=$(date +%s)

    echo "instance-id: shellformation" > "$tmpdir/meta-data"

    # see "Commands at different boot stages" and "Merging multiple cloud-config parts" in docs/knowledge/cloud-init-provisioning.md
    {
        cat <<BASE
#cloud-config
bootcmd:
  - sh -c '[ "\$(date +%s)" -lt $now ] && date -s @$now || true'
  - [ systemctl, mask, ModemManager.service, multipathd.service ]
users:
  - name: $guest_user
    uid: $(id -u)  # same as the host user, so shared files are the guest user's own
    sudo: ALL=(ALL) NOPASSWD:ALL
    shell: /bin/bash
    ssh_authorized_keys:
      - $key
# Run boots skip cloud-init, so this sets the clock from shellformation_now before NTP starts.
write_files:
  - path: /etc/systemd/system/systemd-timesyncd.service.d/shellformation-clock.conf
    content: |
      [Service]
      ExecStartPre=/bin/sh -c 'for a in \$\$(cat /proc/cmdline); do case \$\$a in shellformation_now=*) date -s "@\$\${a#shellformation_now=}";; esac; done'
runcmd:
BASE
        printf '  - chown -R %s:%s /home/%s\n' "$guest_user" "$guest_user" "$guest_user"
        cat <<'BASE'
power_state:
  mode: poweroff
  condition: true
BASE
    } > "$tmpdir/base-data"

    # see "Merging multiple cloud-config parts" in docs/knowledge/cloud-init-provisioning.md
    local b="SHELLFORMATIONMIMEBOUNDARY"
    # Merge-Type behavior: see "Merging multiple cloud-config parts" in docs/knowledge/cloud-init-provisioning.md
    local merge_type="list(append)+dict(no_replace,recurse_array)+str()"
    grep -qF -- "--$b" "$tmpdir/base-data" "$user_config" \
        && { echo "Cloud-init file contains the reserved MIME boundary, cannot compose seed" >&2; exit 1; }
    {
        printf 'Content-Type: multipart/mixed; boundary="%s"\nMIME-Version: 1.0\n\n' "$b"
        printf -- '--%s\nContent-Type: text/cloud-config\nMerge-Type: %s\n\n' "$b" "$merge_type"
        cat "$tmpdir/base-data"
        printf -- '\n--%s\nContent-Type: text/cloud-config\nMerge-Type: %s\n\n' "$b" "$merge_type"
        cat "$user_config"
        printf -- '\n--%s--\n' "$b"
    } > "$tmpdir/user-data"

    for seed_attempt in 1 2 3; do
        port=$(pick_free_port)
        python3 -m http.server "$port" --directory "$tmpdir" --bind 127.0.0.1 &>/dev/null &
        http_pid=$!
        seed_server_reachable "$port" && break
        echo "Seed server port $port unusable, retrying with a new one" >&2
        kill "$http_pid" 2>/dev/null || true; wait "$http_pid" 2>/dev/null || true
        http_pid=""
    done
    [[ -n "$http_pid" ]] || { echo "Could not start the cloud-init seed server, its port kept getting taken by another process" >&2; exit 1; }
    trap 'reset_term; kill '"$http_pid"' 2>/dev/null; wait '"$http_pid"' 2>/dev/null || true; rm -rf "'"$tmpdir"'" "'"$partial"'"' EXIT

    echo "Provisioning VM (a few minutes)..."
    # seed URL on the kernel cmdline (microvm has no SMBIOS)
    # ds=nocloud-net;s=<url> is the NoCloud seed URL, 10.0.2.2 is the host under QEMU user networking
    local seed_arg="ds=nocloud-net;s=http://10.0.2.2:${port}/"
    "$qemu_bin" "${sandbox[@]+"${sandbox[@]}"}" "${machine[@]}" "${acceleration[@]}" -m "$SHELLFORMATION_RAM" -smp "$SHELLFORMATION_CPUS" \
        -kernel "$kernel_path" -initrd "$initrd_path" \
        -append "$kernel_append $seed_arg" \
        -drive "file=$partial,format=qcow2,if=none,id=disk" \
        -device "virtio-blk-$virtio_transport,$virtio_options,drive=disk" \
        -device "virtio-net-$virtio_transport,$virtio_options,netdev=net0" -netdev user,id=net0 \
        -nographic 2>&1 | tee "$log"  # tee: still shown live, kept on disk to check cloud-init's own outcome below
    qemu_status="${PIPESTATUS[0]}"  # PIPESTATUS[0] is QEMU's exit code, not tee's: clean poweroff is 0, non-zero means QEMU failed
    (( qemu_status == 0 )) || { echo "Build VM exited abnormally (status $qemu_status), see $log." >&2; exit "$qemu_status"; }
    # QEMU exiting 0 only means our forced poweroff ran, not that provisioning inside the guest succeeded
    # ModemManager has no modem to find on a microVM and always fails harmlessly, everything else is real
    if grep -E '\[FAILED\]|Failed to (run|start) ' "$log" | grep -qv 'ModemManager\.service'; then
        echo "Provisioning failed inside the guest, see $log for which step. No image was kept." >&2
        exit 1
    fi
    mv "$partial" "$img"
    echo "Done, $img ready (tag: $tag)."
}

cmd_images() {  # ls -lh fields: perm links owner group size month day time/year name
    printf "%-20s %-6s %s\n" NAME SIZE CREATED
    (cd "$images_dir" 2>/dev/null && ls -lh -- *.qcow2 2>/dev/null) \
        | awk '{printf "%-20s %-6s %s %s %s\n", substr($NF,1,length($NF)-6), $5, $6, $7, $8}'
}

cmd_rmi() {  # unconditional: run boots with -snapshot, a live instance keeps its own copy
    validate_tag "${1:-}"
    [[ -f "$images_dir/${1:-}.qcow2" ]] || { echo "Unknown image: ${1:-}" >&2; exit 1; }
    rm -v "$images_dir/$1.qcow2"
    rm -vf "$images_dir/$1.build.log"
}

cmd_list() {
    printf "%-14s %-7s %-6s %s\n" "INSTANCE" "PID" "PORT" "DIRECTORY"
    for f in "$instances_dir"/*.state; do
        [[ -f "$f" ]] || continue
        IFS=$'\t' read -r pid port dir 2>/dev/null < "$f" || { rm -f "$f"; continue; }
        kill -0 "$pid" 2>/dev/null || { rm -f "$f"; continue; }
        printf "%-14s %-7s %-6s %s\n" "$(basename "$f" .state)" "$pid" "$port" "$dir"
    done
}

cmd_stop() {
    if [[ "${1:-}" == "--all" ]]; then
        for f in "$instances_dir"/*.state; do
            [[ -f "$f" ]] || continue
            stop_instance "$f"
        done
        return
    fi
    [[ -n "${1:-}" ]] || { echo "Usage: shellformation stop <instance-id|--all>" >&2; exit 1; }
    validate_tag "$1"
    local f="$instances_dir/${1}.state"
    [[ -f "$f" ]] || { echo "Unknown instance: $1" >&2; exit 1; }
    stop_instance "$f"
}

cmd_ssh() {
    require_tools ssh
    [[ -n "${1:-}" ]] || { echo "Usage: shellformation ssh <instance-id>" >&2; exit 1; }
    validate_tag "$1"
    local f="$instances_dir/${1}.state"
    [[ -f "$f" ]] || { echo "Unknown instance: $1" >&2; exit 1; }
    local pid guest_port dir
    IFS=$'\t' read -r pid guest_port dir 2>/dev/null < "$f" || { rm -f "$f"; echo "Instance $1 is not running" >&2; exit 1; }
    kill -0 "$pid" 2>/dev/null || { rm -f "$f"; echo "Instance $1 is not running" >&2; exit 1; }
    shift
    ssh_guest -tt "$guest_user@localhost" "$@"
}

cmd_run() {
    require_tools "$qemu_bin" ssh python3
    [[ -n "${1:-}" ]] || { echo "Usage: shellformation run <image> [-v <host>:<guest>[:ro]]... [-e KEY=VALUE]... [cmd...]" >&2; exit 1; }
    validate_tag "$1"
    [[ "$SHELLFORMATION_BOOT_TIMEOUT" =~ ^[0-9]+$ ]] || { echo "SHELLFORMATION_BOOT_TIMEOUT must be whole seconds, got: $SHELLFORMATION_BOOT_TIMEOUT" >&2; exit 1; }
    local tag="$1"
    local img="$images_dir/$tag.qcow2"
    [[ -f "$img" ]] || { echo "Unknown image '$tag', build it first: shellformation build -f <name>.cloud-init.yaml" >&2; exit 1; }
    shift

    local vols=() envs=()
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -v|--volume) [[ -n "${2:-}" ]] || { echo "Option $1 needs <host>:<guest>[:ro]" >&2; exit 1; }; vols+=("$2"); shift 2 ;;
            -e|--env) [[ -n "${2:-}" ]] || { echo "Option $1 needs KEY=VALUE" >&2; exit 1; }
                [[ "$2" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]] || { echo "Bad $1 spec: $2 (need KEY=VALUE)" >&2; exit 1; }
                envs+=("$2"); shift 2 ;;
            --) shift; break ;;
            *)  break ;;
        esac
    done

    local id="$(od -An -tx1 -N4 /dev/urandom | tr -d ' \n')"
    local state_file="$instances_dir/${id}.state"
    mkdir -p "$instances_dir"

    # $PWD mounts at the identical path in the guest (see README's Shared directories)
    # fsdev+device built explicitly so the transport follows the board (docs/knowledge/qemu-machine-models.md)
    # security_model=none: real host file operations, done as you
    local share_arguments=(-fsdev "local,id=fs-work,path=$PWD,security_model=none"
              -device "virtio-9p-$virtio_transport,$virtio_options,fsdev=fs-work,mount_tag=work")
    local mounts=("$PWD:$PWD:work:")

    local index=0
    for specification in "${vols[@]+"${vols[@]}"}"; do
        local host_path guest_path read_only=""
        IFS=':' read -r host_path guest_path read_only <<< "$specification"
        [[ -n "$host_path" && -n "$guest_path" ]] || { echo "Bad -v spec: $specification (need <host>:<guest>[:ro])" >&2; exit 1; }
        [[ "$read_only" == "ro" || -z "$read_only" ]] || { echo "Bad -v spec: $specification (only :ro is a valid third field)" >&2; exit 1; }
        [[ -d "$host_path" ]] || mkdir -p "$host_path"
        host_path="$(cd "$host_path" && pwd -P)"  # resolve to an absolute path, QEMU needs one

        local fsdev_options="local,id=fs$index,path=$host_path,security_model=none"
        [[ "$read_only" == "ro" ]] && fsdev_options+=",readonly=on"  # deny writes at the host device, not just the guest mount
        share_arguments+=(-fsdev "$fsdev_options"
             -device "virtio-9p-$virtio_transport,$virtio_options,fsdev=fs$index,mount_tag=vol$index")
        mounts+=("$host_path:$guest_path:vol$index:$read_only")
        ((++index))
    done

    local launch_attempt qemu_pid ssh_error qemu_died boot_start
    qemu_log="" console_log=""  # not local: the EXIT trap reads them after cmd_run has returned
    trap 'reset_term; [[ ! -f "'"$state_file"'" ]] || stop_instance "'"$state_file"'"; kill $(jobs -p) 2>/dev/null || true; rm -f "$qemu_log" "$console_log"' EXIT  # set before QEMU starts, so a Ctrl-C at any moment still stops it
    for launch_attempt in 1 2 3; do
        guest_port=$(pick_free_port)

        # backgrounded with the shell's '&', not a QEMU-side fork, which the sandbox below denies
        qemu_log=$(mktemp); console_log=$(mktemp)
        "$qemu_bin" "${sandbox[@]+"${sandbox[@]}"}" "${machine[@]}" "${acceleration[@]}" -m "$SHELLFORMATION_RAM" -smp "$SHELLFORMATION_CPUS" -snapshot \
            -kernel "$kernel_path" -initrd "$initrd_path" -append "$kernel_append shellformation_now=$(date +%s)" \
            -drive "file=$img,format=qcow2,if=none,id=disk" \
            -device "virtio-blk-$virtio_transport,$virtio_options,drive=disk" \
            -device "virtio-net-$virtio_transport,$virtio_options,netdev=net0" \
            -netdev "user,id=net0,hostfwd=tcp:127.0.0.1:${guest_port}-:22" \
            -display none -serial "file:$console_log" \
            -device "virtio-balloon-$virtio_transport,$virtio_options" "${share_arguments[@]}" &>"$qemu_log" &
        qemu_pid=$!  # $! is the PID of the last backgrounded command, here the QEMU above

        printf "%s\t%s\t%s\n" "$qemu_pid" "$guest_port" "$PWD" > "$state_file"

        printf "Starting VM [$id]"
        qemu_died="" boot_start=$SECONDS
        until ssh_error=$(ssh_guest -o ConnectTimeout=1 -o BatchMode=yes "$guest_user@localhost" true 2>&1); do
            grep -q "Permission denied" <<< "$ssh_error" && { echo
                echo "The guest rejected our SSH key. Image '$tag' was baked with a different key than $keys_dir/vm_key." >&2
                echo "Rebuild it: shellformation rmi $tag && shellformation build -f <config>.cloud-init.yaml" >&2
                exit 1; }
            kill -0 "$qemu_pid" 2>/dev/null || { qemu_died=1; break; }
            (( SECONDS - boot_start < SHELLFORMATION_BOOT_TIMEOUT )) || { echo
                echo "The VM did not become reachable within ${SHELLFORMATION_BOOT_TIMEOUT}s (SHELLFORMATION_BOOT_TIMEOUT). Last guest console lines:" >&2
                tail -n 20 "$console_log" >&2
                exit 1; }
            printf "."; sleep 1
        done
        [[ -z "$qemu_died" ]] && { echo " ready"; break; }
        echo
        # Retries if the port gets stolen. It only breaks QEMU on Linux, on macOS the later bind wins.
        if [[ "$launch_attempt" -lt 3 ]] && grep -qiE "could not set up host forwarding|address already in use" "$qemu_log"; then
            echo "SSH port $guest_port was taken before QEMU could bind it, retrying with a new one" >&2
            rm -f "$qemu_log" "$console_log" "$state_file"
            continue
        fi
        echo "QEMU exited before SSH was reachable:" >&2
        cat "$qemu_log" >&2
        exit 1
    done

    for mount in "${mounts[@]}"; do
        local guest_path tag read_only mount_options guest_path_quoted
        IFS=':' read -r _ guest_path tag read_only <<< "$mount"
        mount_options="trans=virtio,version=9p2000.L"
        [[ "$read_only" == "ro" ]] && mount_options+=",ro"
        guest_path_quoted=$(printf '%q' "$guest_path")  # guest_path comes from a user-supplied -v spec, quote it for the remote shell
        # guest user first, so parents it creates under ~ stay writable (~/.local). sudo for paths outside its reach, like $PWD's
        ssh_guest "$guest_user@localhost" "{ mkdir -p $guest_path_quoted 2>/dev/null || sudo mkdir -p $guest_path_quoted; } && (mountpoint -q $guest_path_quoted || sudo mount -t 9p -o $mount_options '$tag' $guest_path_quoted)"
    done

    local env_cmds=""
    for e in "${envs[@]+"${envs[@]}"}"; do env_cmds+="export $(printf '%q' "$e"); "; done  # turns each -e KEY=VALUE into an export statement run before the guest command

    local working_directory_quoted; working_directory_quoted=$(printf '%q' "$PWD")  # quote for the remote shell, $PWD can contain a single quote
    if [[ $# -gt 0 ]]; then
        ssh_guest -tt "$guest_user@localhost" "cd $working_directory_quoted; ${env_cmds}exec$(printf ' %q' "$@")" || true
    else
        ssh_guest -tt "$guest_user@localhost" "cd $working_directory_quoted; ${env_cmds}[ -x /etc/shellformation/entrypoint ] && exec /etc/shellformation/entrypoint || exec \${SHELL:-/bin/bash} -l" || true
    fi
}

case "${1:-}" in
    --help|-h)
        cat <<'EOF'
Usage: shellformation [command]

  run <image> [-v <host>:<guest>[:ro]]... [-e KEY=VALUE]... [cmd...]
                Boot the named image's VM, mount $PWD at the same path in the
                guest, run cmd if given, else the image's
                /etc/shellformation/entrypoint, else a login shell. Destroys
                the VM on exit. Each invocation gets its own isolated VM.
                  -v, --volume <host>:<guest>[:ro]  Mount an extra host folder
                                                    (repeatable, read-write
                                                    unless suffixed :ro)
                  -e, --env KEY=VALUE               Set an extra guest
                                                    environment variable
                                                    (repeatable)
  build -f <name>.cloud-init.yaml [-t <image>]
                Build a named image (tag defaults to the file's basename)
                  -f, --file <name>.cloud-init.yaml  Cloud-init config to build from
                  -t, --tag <image>                  Image name (default: file's basename)
  images        List built images
  rmi <image>   Remove a built image
  list, ps      List running VM instances
  ssh <id>      SSH into a running VM (use 'list' to find the id)
  stop <id>     Stop a running VM (use 'list' to find the id)
  stop --all    Stop all running VMs
  --help        Show this help

Environment variables:

  SHELLFORMATION_RAM           Guest RAM, e.g. 4G (default: 2G)
  SHELLFORMATION_CPUS          Guest vCPU count (default: 2)
  SHELLFORMATION_DISK_SIZE     Guest disk size, set once at build time (default: 10G)
  SHELLFORMATION_BOOT_TIMEOUT  Seconds run waits for the VM to boot (default: 120)
  SHELLFORMATION_DATA          Where images, instances and the VM key live (default: ~/.shellformation)
EOF
        ;;
    build)      shift; cmd_build "$@" ;;
    images)     cmd_images ;;
    rmi)        shift; cmd_rmi "$@" ;;
    list|ps)    cmd_list ;;
    ssh)        shift; cmd_ssh "$@" ;;
    stop)       shift; cmd_stop "$@" ;;
    run)        shift; cmd_run "$@" ;;
    "")         echo "No command given. See --help." >&2; exit 1 ;;
    *)          echo "Unknown command: $1. See --help." >&2; exit 1 ;;
esac
