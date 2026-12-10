#!/usr/bin/env bash
# Framework mechanics check, fast, minimal image. See e2e_examples.sh for the real examples.
# Needs QEMU/KVM and network. Isolated SHELLFORMATION_DATA under /tmp, real one untouched.
# Cleanup trap can't catch SIGKILL, a bash limitation, not a bug.
set -uo pipefail  # no -e, a failed check should not abort the rest of the suite

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/e2e_helpers.sh"
e2e_setup

title "end-to-end tests"
echo "A set of tests to make sure the project works. It'll take some minutes."
echo "Time to go grab a coffee."

help_has_env_and_flags() {
    local out; out=$(shellformation --help)
    for s in SHELLFORMATION_RAM SHELLFORMATION_CPUS SHELLFORMATION_DISK_SIZE SHELLFORMATION_BOOT_TIMEOUT -v, --volume -e, --env; do
        grep -qF -- "$s" <<< "$out" || return 1
    done
}

section "0. Setup sanity"
check "--help mentions env vars and flags" "" -- help_has_env_and_flags

refuses_to_run_as_root() {
    local shim out
    shim=$(mktemp -d)
    printf '#!/bin/sh\n[ "$1" = -u ] && echo 0 || exec /usr/bin/id "$@"\n' > "$shim/id" && chmod +x "$shim/id"  # fake id: "id -u" answers 0 (root)
    out=$(PATH="$shim:$PATH" shellformation images 2>&1)
    rm -rf "$shim"
    echo "$out"  # shown on failure
    grep -qF "Don't run shellformation as root" <<< "$out"
}
check "refuses to run as root" "" -- refuses_to_run_as_root

echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "0.1. Path traversal in rmi/stop/ssh ids rejected"
section_seconds=0
check "rmi rejects path traversal tag" "Bad image name" -- shellformation rmi '../../../../tmp/should-not-be-touched'
check "stop rejects path traversal id" "Bad image name" -- shellformation stop '../../../../tmp/should-not-be-touched'
check "ssh rejects path traversal id" "Bad image name" -- shellformation ssh '../../../../tmp/should-not-be-touched' echo hi

data_dir_self_heals_to_owner_only() {
    chmod 755 "$SHELLFORMATION_DATA"  # force it loose first, to prove a real self-heal
    shellformation --help &>/dev/null
    local mode; mode="$(stat -c '%a' "$SHELLFORMATION_DATA" 2>/dev/null || stat -f '%Lp' "$SHELLFORMATION_DATA")"
    echo "mode=$mode"  # shown on failure
    [[ "$mode" == "700" ]]
}

echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "0.2. Data directory is owner-only, self-heals if loose"
section_seconds=0
check "SHELLFORMATION_DATA ends up mode 700" "" -- data_dir_self_heals_to_owner_only

reaps_a_stale_run_but_not_a_live_one() {
    local dead_dir live_dir
    dead_dir=$(mktemp -d "/tmp/shellformation-tests-XXXXXX-9999999")   # unreachable PID, looks dead
    live_dir=$(mktemp -d "/tmp/shellformation-tests-XXXXXX-$$")        # our own PID, looks alive
    mkdir -p "$dead_dir/instances" "$live_dir/instances"
    sleep 20 & local leaked_pid=$!
    sleep 20 & local live_pid=$!
    printf '%s\t0\t/tmp\n' "$leaked_pid" > "$dead_dir/instances/leaked.state"
    printf '%s\t0\t/tmp\n' "$live_pid" > "$live_dir/instances/leaked.state"
    reap_stale_runs
    local dead_gone="no" live_gone="no" leaked_dead="no" live_dead="no"
    [[ -d "$dead_dir" ]] || dead_gone="yes"
    [[ -d "$live_dir" ]] || live_gone="yes"
    kill -0 "$leaked_pid" 2>/dev/null || leaked_dead="yes"
    kill -0 "$live_pid" 2>/dev/null || live_dead="yes"
    kill "$leaked_pid" "$live_pid" 2>/dev/null; rm -rf "$dead_dir" "$live_dir"  # belt and suspenders
    echo "dead_dir_gone=$dead_gone leaked_pid_dead=$leaked_dead live_dir_gone=$live_gone live_pid_dead=$live_dead"
    [[ "$dead_gone" == "yes" && "$leaked_dead" == "yes" && "$live_gone" == "no" && "$live_dead" == "no" ]]
}

echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "0.3. Stale runs from a killed prior invocation are reaped, live ones are left alone"
section_seconds=0
check "reap_stale_runs kills a dead run's leaked VM, spares a live run's" "" -- reaps_a_stale_run_but_not_a_live_one

# "test" is the minimal image, e2e_examples.sh covers the real published ones
echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "1. Build"
section_seconds=0
check "build test" "Done, " -- shellformation build -f "$repo_root/examples/test.cloud-init.yaml"
images_lists_test() { shellformation images | grep -q "^test "; }
check "images lists it" "" -- images_lists_test
check "rebuild without rmi refuses" "to rebuild" -- shellformation build -f "$repo_root/examples/test.cloud-init.yaml"
check "build -t override" "Done, " -- shellformation build -f "$repo_root/examples/test.cloud-init.yaml" -t test-tag-test
shellformation rmi test-tag-test &>/dev/null

self_heals_corrupt_download() {
    local out rc=0
    out=$(shellformation build -f "$repo_root/examples/test.cloud-init.yaml" -t corrupt-test 2>&1) || rc=$?
    echo "$out"  # shown on failure
    [[ $rc -eq 0 ]] && grep -qF "Checksum mismatch" <<< "$out" && grep -qF "Done, " <<< "$out"
}

# pgrep -f alone could match an unrelated process, so we check the whole tree
descendants_of() {
    local pid="$1" child
    for child in $(pgrep -P "$pid" 2>/dev/null); do
        echo "$child"
        descendants_of "$child"
    done
}

seed_server_binds_loopback_only() {
    (shellformation build -f "$repo_root/examples/test.cloud-init.yaml" -t bind-test &>/dev/null) &
    local build_pid=$! http_pid="" listen pid
    for _ in $(seq 30); do
        for pid in $(descendants_of "$build_pid"); do
            ps -p "$pid" -o args= 2>/dev/null | grep -q 'http\.server' && { http_pid="$pid"; break 2; }
        done
        sleep 1
    done
    [[ -n "$http_pid" ]] && listen=$(listen_addresses "$http_pid")
    echo "http_pid=$http_pid listen=[$listen]"  # shown on failure
    wait "$build_pid" 2>/dev/null
    shellformation rmi bind-test &>/dev/null
    [[ -n "$http_pid" ]] && grep -q '127\.0\.0\.1:' <<< "$listen" && ! grep -qE '(\*|0\.0\.0\.0):' <<< "$listen"
}

echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "1.1. Seed server network binding"
section_seconds=0
check "cloud-init seed server binds loopback only" "" -- seed_server_binds_loopback_only

# Rebuilds PATH without gpg, via symlink copies of every other dir
build_path_without_gpg() {
    local copies_root; copies_root=$(mktemp -d)
    local new_path="" dir i=0 f
    while IFS= read -r dir; do
        if [[ -n "$dir" && -e "$dir/gpg" ]]; then
            local dir_copy="$copies_root/$((i++))"
            mkdir -p "$dir_copy"
            for f in "$dir"/*; do
                [[ "$(basename "$f")" == "gpg" ]] && continue
                ln -s "$f" "$dir_copy/$(basename "$f")" 2>/dev/null
            done
            new_path+="$dir_copy:"
        else
            new_path+="$dir:"
        fi
    done <<< "$(tr ':' '\n' <<< "$PATH")"
    echo "$copies_root"
    echo "${new_path%:}"
}

gpg_missing_warns_and_still_builds() {
    command -v gpg &>/dev/null || { echo "gpg not installed on this machine, skipping (the missing-gpg path is already exercised by every build above)"; return 0; }
    local copies_root stripped_path out
    { read -r copies_root; read -r stripped_path; } < <(build_path_without_gpg)
    out=$(PATH="$stripped_path" shellformation build -f "$repo_root/examples/test.cloud-init.yaml" -t gpg-missing-test 2>&1)
    shellformation rmi gpg-missing-test &>/dev/null
    rm -rf "$copies_root"
    echo "$out"  # shown on failure
    grep -qF "gpg is not installed" <<< "$out" && grep -qF "Done, " <<< "$out"
}

echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "1.2. GPG signature check on Ubuntu's checksums"
section_seconds=0
check "build warns and still succeeds when gpg is hidden from PATH" "" -- gpg_missing_warns_and_still_builds

install_port_thief() {
    local shim_dir; shim_dir=$(mktemp -d)
    local steal_token; steal_token=$(mktemp)
    local steal_log; steal_log=$(mktemp)
    cat > "$shim_dir/python3" <<'SHIM'
#!/usr/bin/env bash
if [[ "$1" == "-c" && "$2" == *"s.bind(('',0))"* && -e "$STEAL_TOKEN" ]]; then
    rm -f "$STEAL_TOKEN"
    port=$("$REAL_PYTHON3" "$@")
    confirm=$(mktemp -u); mkfifo "$confirm"
    "$REAL_PYTHON3" -c "
import socket, time
s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(('127.0.0.1', $port))
s.listen(1)
open('$confirm', 'w').write('x')
time.sleep(5)
" </dev/null >/dev/null 2>&1 &  # redirected, or the caller's port=$(...) waits for the thief to exit and the port is free again
    disown
    read -r _ < "$confirm"  # blocks until the thief's own bind() has actually completed
    rm -f "$confirm"
    echo "stole $port" >> "$STEAL_LOG"
    echo "$port"
    exit 0
fi
exec "$REAL_PYTHON3" "$@"
SHIM
    chmod +x "$shim_dir/python3"
    echo "$shim_dir"
    echo "$steal_token"
    echo "$steal_log"
}

port_theft_recovers_on_build() {
    local shim_dir steal_token steal_log
    { read -r shim_dir; read -r steal_token; read -r steal_log; } < <(install_port_thief)
    local out rc=0
    out=$(REAL_PYTHON3="$(command -v python3)" STEAL_TOKEN="$steal_token" STEAL_LOG="$steal_log" PATH="$shim_dir:$PATH" \
        shellformation build -f "$repo_root/examples/test.cloud-init.yaml" -t port-theft-build-test 2>&1) || rc=$?
    local stole; stole=$(cat "$steal_log" 2>/dev/null)
    shellformation rmi port-theft-build-test &>/dev/null
    rm -rf "$shim_dir"; rm -f "$steal_token" "$steal_log"
    echo "rc=$rc stole=[$stole]"  # shown on failure
    echo "$out"  # shown on failure
    [[ -n "$stole" ]] && [[ $rc -eq 0 ]] && grep -qF "Done, " <<< "$out" || return 1
    # "unusable, retrying" is direct proof the retry fired, only demandable on Linux
    ! on_linux || grep -qF "unusable, retrying" <<< "$out"
}

echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "1.3. Ephemeral port theft (build's seed server)"
section_seconds=0
check "build survives a stolen seed-server port" "" -- port_theft_recovers_on_build

# reset_term must undo every terminal mode a stuck/killed TUI guest command can leave behind.
reset_term_clears_stuck_tui_modes() {
    local synth tracker out verdict rc
    synth=$(mktemp); tracker=$(mktemp)
    cat > "$synth" << 'EOF'
source "$1/shellformation.sh" --help &>/dev/null
# Simulates a TUI that entered these modes and died before undoing them.
printf '\033[?1049h\033[?1000h\033[?1002h\033[?1003h\033[?1006h\033[?1004h\033[?2004h\033[?25l\033=\033[?7l\033[5;10r\033(0\033[1;31m'
reset_term
EOF
    cat > "$tracker" << 'EOF'
import re, sys
data = sys.stdin.buffer.read()
# (name, mode a stuck TUI can leave set, what reset_term must restore it to)
modes = [
    ("alt screen",          rb"\x1b\[\?1049h", rb"\x1b\[\?1049l"),
    ("mouse x10",            rb"\x1b\[\?1000h", rb"\x1b\[\?1000l"),
    ("mouse btn-event",      rb"\x1b\[\?1002h", rb"\x1b\[\?1002l"),
    ("mouse any-event",      rb"\x1b\[\?1003h", rb"\x1b\[\?1003l"),
    ("mouse sgr",            rb"\x1b\[\?1006h", rb"\x1b\[\?1006l"),
    ("focus reporting",      rb"\x1b\[\?1004h", rb"\x1b\[\?1004l"),
    ("bracketed paste",      rb"\x1b\[\?2004h", rb"\x1b\[\?2004l"),
    ("hidden cursor",        rb"\x1b\[\?25l",   rb"\x1b\[\?25h"),
    ("app keypad",           rb"\x1b=",         rb"\x1b>"),
    ("autowrap off",         rb"\x1b\[\?7l",    rb"\x1b\[\?7h"),
    ("narrow scroll region", rb"\x1b\[\d+;\d+r", rb"\x1b\[r"),
    ("line-draw charset",    rb"\x1b\(0",       rb"\x1b\(B"),
]
stuck = []
for name, bad, good in modes:
    last_bad = max([m.start() for m in re.finditer(bad, data)], default=-1)
    if last_bad == -1:
        continue
    last_good = max([m.start() for m in re.finditer(good, data)], default=-1)
    if last_good <= last_bad:
        stuck.append(name)
print(("STUCK: " + ", ".join(stuck)) if stuck else "all modes restored")
sys.exit(1 if stuck else 0)
EOF
    out=$(run_under_pty bash "$synth" "$repo_root")
    verdict=$(printf '%s' "$out" | python3 "$tracker"); rc=$?
    rm -f "$synth" "$tracker"
    echo "$verdict"  # shown on failure
    return "$rc"
}

echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "1.4. reset_term clears stuck TUI terminal modes"
section_seconds=0
check "reset_term restores alt screen, mouse, paste, cursor, keypad, scroll region, charset" "" -- reset_term_clears_stuck_tui_modes
reset_term_keeps_cursor_in_place() {
    bash -c 'source "$1/shellformation.sh" --help &>/dev/null; reset_term' _ "$repo_root" | python3 -c '
import sys
d = sys.stdin.buffer.read()
# Without a \x1b7 (save cursor) first, 1049l restores an old cursor position and a scroll region reset homes it
bare = d.replace(b"\x1b7\x1b[?1049l", b"").replace(b"\x1b7\x1b[r\x1b8", b"")
sys.exit(1 if b"\x1b[?1049l" in bare or b"\x1b[r" in bare else 0)'
}
check "reset_term never moves the cursor" "" -- reset_term_keeps_cursor_in_place

echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "2. Corrupted-download retry"
section_seconds=0
kernel_file=$(ls "$SHELLFORMATION_DATA"/images/*-vmlinuz-generic 2>/dev/null | head -1)
if [[ -n "$kernel_file" ]]; then
    truncate -s 1K "$kernel_file"
    check "self-heals a corrupt cached artifact" "" -- self_heals_corrupt_download
    shellformation rmi corrupt-test &>/dev/null
else
    record_fail "self-heals a corrupt cached artifact" "no cached kernel file found to corrupt"
fi

seed_server_cleaned_up_after_failure() {
    local bad_config="$SHELLFORMATION_DATA/build-fail.cloud-init.yaml"
    cat > "$bad_config" <<'YAML'
#cloud-config
runcmd:
  - [ systemctl, start, shellformation-test-missing.service ]
YAML
    local private_tmp after rc=0 leftover
    private_tmp=$(mktemp -d)  # the seed server serves a dir under it, so only this build's server matches below
    TMPDIR="$private_tmp" shellformation build -f "$bad_config" -t build-fail-test &>/dev/null || rc=$?
    after=$(pgrep -f "http\.server.*--directory $private_tmp/")
    leftover=$(ls "$SHELLFORMATION_DATA/images/" | grep '^build-fail-test\.qcow2')  # the image or its .partial
    shellformation rmi build-fail-test &>/dev/null
    rm -rf "$private_tmp"
    echo "rc=$rc after=[$after] leftover=[$leftover]"  # shown on failure
    # non-zero rc proves the guest-provisioning-failed path actually ran
    [[ $rc -ne 0 && -z "$after" && -z "$leftover" ]]
}

mime_boundary_collision_cleans_up_tmpdir() {
    local bad_config="$SHELLFORMATION_DATA/mime-collision.cloud-init.yaml"
    printf '#cloud-config\n# reserved boundary, must trigger the check: --SHELLFORMATIONMIMEBOUNDARY\n' > "$bad_config"
    local private_tmp after out rc=0
    private_tmp=$(mktemp -d)  # a private TMPDIR, so tmpdirs of unrelated processes can't show up in the listing
    out=$(TMPDIR="$private_tmp" shellformation build -f "$bad_config" -t mime-fail-test 2>&1) || rc=$?  # fails before QEMU starts
    after=$(ls -A "$private_tmp")
    shellformation rmi mime-fail-test &>/dev/null
    rm -rf "$private_tmp"
    echo "$out"  # shown on failure
    echo "rc=$rc after=[$after]"  # shown on failure
    [[ $rc -ne 0 ]] && grep -qF "reserved MIME boundary" <<< "$out" && [[ -z "$after" ]]
}

echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "3. Build-failure cleanup"
section_seconds=0
check "failed build leaves no orphaned seed server and no image" "" -- seed_server_cleaned_up_after_failure
check "MIME boundary collision cleans up its tmpdir" "" -- mime_boundary_collision_cleans_up_tmpdir

entrypoint_execs() {
    local script
    script=$(shellformation run test -- cat /etc/shellformation/entrypoint) || return 1
    echo "$script"  # shown on failure
    grep -qF -- "shellformation-test-entrypoint-ok" <<< "$script"
}

echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "4. Run, default entrypoint"
section_seconds=0
check "entrypoint execs the right script" "" -- entrypoint_execs

echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "5. Generic run flags"
section_seconds=0
check "-v mounts read-write" "WRITE_OK" -- shellformation run test -v /tmp/sf-test-rw:/data -- sh -c 'touch /data/test-rw && echo WRITE_OK || echo WRITE_FAILED_BAD'
check "--volume :ro blocks writes" "WRITE_BLOCKED_OK" -- shellformation run test --volume /tmp/sf-test-ro:/ro:ro -- sh -c 'touch /ro/test && echo WRITE_SUCCEEDED_BAD || echo WRITE_BLOCKED_OK'
check "-v under guest home leaves created parents to the guest user" "PARENT_OWNED_OK" -- shellformation run test -v /tmp/sf-test-rw:/home/sandbox/.sf-parent/data -- sh -c 'mkdir /home/sandbox/.sf-parent/sibling && echo PARENT_OWNED_OK || echo PARENT_OWNED_BAD'
check "-e sets guest env" "MY_VAR=hello" -- shellformation run test -e MY_VAR=hello -- sh -c 'echo "MY_VAR=$MY_VAR"'
check "--env long form" "MY_VAR=hello" -- shellformation run test --env MY_VAR=hello -- sh -c 'echo "MY_VAR=$MY_VAR"'
check "cmd override with --" "shellformation.sh" -- shellformation run test -- ls -la
check "cmd override without --" "shellformation.sh" -- shellformation run test ls -la
check "-v bad spec rejected" "need <host>:<guest>[:ro]" -- shellformation run test -v onlyonefield
check "-e bad spec (no =) rejected" "need KEY=VALUE" -- shellformation run test -e NOEQUALSSIGN
check "-e bad spec (bad name) rejected" "need KEY=VALUE" -- shellformation run test -e 1BADNAME=x

echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "5.1. Paths with a single quote are escaped, not injected, for the guest shell"
section_seconds=0
mount_path_with_quote_is_escaped() {
    local host_dir="/tmp/sf-quote's-dir"
    mkdir -p "$host_dir"
    shellformation run test -v "$host_dir:/data" -- sh -c 'touch /data/marker && echo MOUNT_QUOTE_OK || echo MOUNT_QUOTE_BAD'
}
check "-v host path with a single quote mounts safely" "MOUNT_QUOTE_OK" -- mount_path_with_quote_is_escaped

working_directory_with_quote_is_escaped() {
    local dir="/tmp/sf-quote's-cwd"
    mkdir -p "$dir"
    (cd "$dir" && shellformation run test -- pwd)
}
check "working directory with a single quote is preserved" "/tmp/sf-quote's-cwd" -- working_directory_with_quote_is_escaped

echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "5.2. Shared folders behave like a local folder of the host user"
section_seconds=0
fresh_dir() { rm -rf "$1" && mkdir -p "$1" && cd -P "$1"; }  # -P: macOS /tmp is a symlink

guest_uid_matches_host() {
    local out
    out=$(shellformation run test -- id -u | tr -d '\r')
    echo "$out"  # shown on failure
    grep -qxF "$(id -u)" <<< "$out"
}
existing_files_writable_without_chown() (
    fresh_dir /tmp/sf-test-existing
    echo before > notes.txt
    mkdir -p .git/objects && echo blob > .git/objects/ab && chmod 444 .git/objects/ab  # git stores objects read-only
    local out
    out=$(shellformation run test -- sh -c 'echo after >> notes.txt && echo APPEND_OK' 2>&1)
    echo "$out"  # shown on failure
    grep -qF APPEND_OK <<< "$out" && grep -qF after notes.txt && [[ ! -w .git/objects/ab ]]
)
guest_metadata_is_real_on_host() (
    fresh_dir /tmp/sf-test-metadata
    shellformation run test -- sh -c 'printf "#!/bin/sh\necho SCRIPT_RAN\n" > tool.sh && chmod +x tool.sh && ln -s tool.sh link.sh'
    [[ -O tool.sh && -x tool.sh && -L link.sh ]] && ./link.sh | grep -qF SCRIPT_RAN
)
guest_root_cannot_chown_host_files() (
    fresh_dir /tmp/sf-test-chown
    touch mine
    local out
    out=$(shellformation run test -- sh -c 'sudo chown root:root mine; echo CHOWN_TRIED' 2>&1)  # the guest prints CHOWN_TRIED after trying, so a VM that never booted fails here
    echo "$out"  # shown on failure
    grep -qF CHOWN_TRIED <<< "$out" && [[ -O mine ]]
)
check "guest user has the host user's UID" "" -- guest_uid_matches_host
check "existing host files are writable, no chown needed" "" -- existing_files_writable_without_chown
check "guest chmod +x and symlinks are real on the host" "" -- guest_metadata_is_real_on_host
check "guest root can't chown host files" "" -- guest_root_cannot_chown_host_files
guest_root_cannot_create_device_files() (
    fresh_dir /tmp/sf-test-mknod
    local out
    out=$(shellformation run test -- sh -c 'sudo mknod devnode c 1 3; echo MKNOD_TRIED' 2>&1)  # tries to create a copy of /dev/null in the shared folder. The guest prints MKNOD_TRIED after trying, so a VM that never booted fails here
    echo "$out"  # shown on failure
    grep -qF MKNOD_TRIED <<< "$out" && [[ ! -e devnode ]]
)
host_symlink_does_not_leak_outside_files() (
    mkdir -p /tmp/sf-test-outside && echo HOST_SECRET > /tmp/sf-test-outside/secret  # outside every share
    fresh_dir /tmp/sf-test-symlink
    ln -s /tmp/sf-test-outside/secret link
    local out
    out=$(shellformation run test -- sh -c 'cat link; echo CAT_TRIED' 2>&1)  # the guest prints CAT_TRIED after trying, so a VM that never booted fails here
    echo "$out"  # shown on failure
    grep -qF CAT_TRIED <<< "$out" && ! grep -qF HOST_SECRET <<< "$out"
)
check "guest root can't create device files on the host" "" -- guest_root_cannot_create_device_files
check "a project symlink to a host file doesn't leak that file" "" -- host_symlink_does_not_leak_outside_files
check "guest root can't write a :ro volume" "WRITE_BLOCKED_OK" -- shellformation run test --volume /tmp/sf-test-ro:/ro:ro -- sh -c 'sudo touch /ro/test && echo WRITE_SUCCEEDED_BAD || echo WRITE_BLOCKED_OK'

# two VMs update one shared file at the same time, no update may be lost
two_vms_update_one_file_under_a_mkdir_lock() (
    fresh_dir /tmp/sf-test-concurrency
    echo 0 > counter
    local increments=200
    local script='
        touch "ready.$1"
        until [ -e ready.a ] && [ -e ready.b ]; do sleep 0.1; done  # start together, boot times differ
        i=0
        while [ "$i" -lt '"$increments"' ]; do
            until mkdir counter.lock 2>/dev/null; do sleep 0.01; done
            n=$(cat counter)
            case "$n" in ""|*[!0-9]*) echo "TORN_READ:$n"; rmdir counter.lock; exit 1 ;; esac
            sleep 0.01  # widen the race, so a broken lock loses updates
            echo $((n + 1)) > "counter.tmp.$1" && mv "counter.tmp.$1" counter
            rmdir counter.lock
            i=$((i + 1))
        done
        echo "DONE_$1"'
    shellformation run test -- sh -c "$script" sh a &>vm-a.log &
    local pid_a=$!
    shellformation run test -- sh -c "$script" sh b &>vm-b.log
    wait "$pid_a"
    cat vm-a.log vm-b.log  # shown on failure
    echo "counter=$(cat counter)"
    grep -qF DONE_a vm-a.log && grep -qF DONE_b vm-b.log && [[ "$(cat counter)" == "$((2 * increments))" && ! -e counter.lock ]]
)
# VMs judge whether a lock is abandoned by its timestamp
guest_clock_matches_host() {
    local before after guest
    before=$(date +%s)
    guest=$(shellformation run test -- date +%s | tr -d '\r' | grep -xE '[0-9]+' | tail -n 1)  # skip run's own start and stop lines
    after=$(date +%s)
    echo "host $before..$after, guest $guest"  # shown on failure
    [[ "$guest" =~ ^[0-9]+$ ]] && (( guest >= before - 2 && guest <= after + 2 ))
}
check "two VMs update one shared file under a mkdir lock, no update lost" "" -- two_vms_update_one_file_under_a_mkdir_lock
check "guest clock matches the host clock" "" -- guest_clock_matches_host

echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "6. Instance management"
section_seconds=0
t0=$(date +%s)
bg_pids=()
for i in 1 2; do shellformation run test -- sleep 120 &>"$SHELLFORMATION_DATA/bg-$i.log" & bg_pids+=("$!"); done  # to files, not the terminal: shown on failure, deleted with the test data
n=0
for _ in $(seq 30); do
    n=$(shellformation list | tail -n +2 | grep -c .)
    [[ "$n" -eq 2 ]] && break
    sleep 1
done
test_seconds=$(( $(date +%s) - t0 ))
section_seconds=$((section_seconds + test_seconds))
total_seconds=$((total_seconds + test_seconds))
[[ "$n" -eq 2 ]] && record_pass "two concurrent instances listed" || record_fail "two concurrent instances listed" "saw $n instance(s)$(for f in "$SHELLFORMATION_DATA"/bg-*.log; do printf "\n--- %s\n" "$f"; cat "$f"; done)"
id1=$(shellformation list | tail -n +2 | awk 'NR==1{print $1}')
id2=$(shellformation list | tail -n +2 | awk 'NR==2{print $1}')
check "ssh reaches a running instance" "SSH_OK" -- shellformation ssh "$id1" echo SSH_OK
hostfwd_binds_loopback_only() {
    local id="$1" pid listen
    pid=$(cut -f1 "$SHELLFORMATION_DATA/instances/${id}.state")
    listen=$(listen_addresses "$pid")
    echo "pid=$pid listen=[$listen]"  # shown on failure
    grep -q '127\.0\.0\.1:' <<< "$listen" && ! grep -qE '(\*|0\.0\.0\.0):' <<< "$listen"
}
check "ssh hostfwd binds loopback only" "" -- hostfwd_binds_loopback_only "$id1"
virtio_devices_have_in_order_off() {  # reads how QEMU was started for this VM, every virtual device must switch in-order off
    local id="$1" pid devices missing
    pid=$(cut -f1 "$SHELLFORMATION_DATA/instances/${id}.state")
    devices=$(ps -ww -p "$pid" -o args= | tr ' ' '\n' | grep '^virtio-')  # the virtual devices on QEMU's command line, one per line
    missing=$(grep -v 'in_order=off' <<< "$devices")
    echo "devices=[$devices] missing=[$missing]"  # shown on failure
    [[ $(grep -c . <<< "$devices") -ge 4 && -z "$missing" ]]  # every VM has at least 4 (disk, network, memory balloon, shared folder), fewer means we read the wrong process
}
check "every virtio device has in_order=off" "" -- virtio_devices_have_in_order_off "$id1"
shellformation stop "$id1" &>/dev/null
stops_only_target() {
    local stopped="$1" survivor="$2" listed
    listed=$(shellformation list | tail -n +2 | awk '{print $1}')
    echo "$listed"  # shown on failure
    ! grep -qx "$stopped" <<< "$listed" && grep -qx "$survivor" <<< "$listed"
}
check "stop <id> stops just that one" "" -- stops_only_target "$id1" "$id2"
t0=$(date +%s)
shellformation stop --all &>/dev/null
wait "${bg_pids[@]}" 2>/dev/null  # let both backgrounded runs finish their own cleanup
n=$(shellformation list | tail -n +2 | grep -c .)
test_seconds=$(( $(date +%s) - t0 ))
section_seconds=$((section_seconds + test_seconds))
total_seconds=$((total_seconds + test_seconds))
[[ "$n" -eq 0 ]] && record_pass "stop --all stops the rest" || record_fail "stop --all stops the rest" "saw $n instance(s) still running"

# an empty state file fails the read itself, not kill -0, unlike the checks above
ssh_on_empty_state_file_is_clean() {
    local id="ghost-ssh-$$" out rc=0
    : > "$SHELLFORMATION_DATA/instances/$id.state"
    out=$(shellformation ssh "$id" echo hi 2>&1) || rc=$?
    echo "$out"  # shown on failure
    [[ $rc -ne 0 ]] && grep -qF "is not running" <<< "$out" && [[ ! -f "$SHELLFORMATION_DATA/instances/$id.state" ]]
}
list_skips_empty_state_file_cleanly() {
    local id="ghost-list-$$" out
    : > "$SHELLFORMATION_DATA/instances/$id.state"
    out=$(shellformation list 2>&1)
    echo "$out"  # shown on failure
    ! grep -q "^$id " <<< "$out" && [[ ! -f "$SHELLFORMATION_DATA/instances/$id.state" ]]
}
stop_on_empty_state_file_is_clean() {
    local id="ghost-stop-$$" out rc=0
    : > "$SHELLFORMATION_DATA/instances/$id.state"
    out=$(shellformation stop "$id" 2>&1) || rc=$?
    echo "$out"  # shown on failure
    [[ $rc -eq 0 ]] && grep -qF "Cleaned stale" <<< "$out" && [[ ! -f "$SHELLFORMATION_DATA/instances/$id.state" ]]
}

echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "6.1. Empty/vanished state files are handled cleanly, no raw shell errors"
section_seconds=0
check "ssh on an empty state file gives a clean error" "" -- ssh_on_empty_state_file_is_clean
check "list skips an empty state file cleanly" "" -- list_skips_empty_state_file_cleanly
check "stop on an empty state file cleans up quietly" "" -- stop_on_empty_state_file_is_clean

run_interrupt_cleans_up() {  # $1: seconds into run to interrupt
    local tmp before after run_pid left
    tmp=$(mktemp -d)  # a private TMPDIR, so other shellformation runs on this host can't show up in the listing
    before=$(find "$tmp" -maxdepth 1 -name 'tmp.*' 2>/dev/null | sort)
    TMPDIR="$tmp" "$repo_root/shellformation.sh" run test -- sleep 120 &>/dev/null &  # the script itself, a backgrounded function would be a subshell and get the signal instead
    run_pid=$!
    sleep "$1"
    kill -TERM "$run_pid" 2>/dev/null  # SIGINT is ignored for a script's own background jobs
    wait "$run_pid" 2>/dev/null
    for _ in 1 2 3 4 5; do  # QEMU may take a moment to exit after its signal
        left=$(pgrep -f "$SHELLFORMATION_DATA/images/test.qcow2") || break
        sleep 1
    done
    after=$(find "$tmp" -maxdepth 1 -name 'tmp.*' 2>/dev/null | sort)
    echo "before=[$before] after=[$after] qemu_left=[$left]"  # shown on failure
    rm -rf "$tmp"
    [[ "$after" == "$before" && -z "$left" ]]
}

echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "6.2. run cleans up after itself, also when interrupted"
section_seconds=0
for delay in 0.1 0.3 0.5 1; do  # several moments, to hit before and after the state file exists
    check "Ctrl-C ${delay}s into run leaves no QEMU and no log" "" -- run_interrupt_cleans_up "$delay"
done
normal_run_cleans_up() {
    local tmp before after left rc=0
    tmp=$(mktemp -d)  # a private TMPDIR, so other shellformation runs on this host can't show up in the listing
    before=$(find "$tmp" -maxdepth 1 -name 'tmp.*' 2>/dev/null | sort)
    TMPDIR="$tmp" shellformation run test -- true &>/dev/null || rc=$?  # a VM that never booted also leaves nothing behind, so also require run to succeed
    after=$(find "$tmp" -maxdepth 1 -name 'tmp.*' 2>/dev/null | sort)
    left=$(pgrep -f "$SHELLFORMATION_DATA/images/test.qcow2")
    echo "rc=$rc before=[$before] after=[$after] qemu_left=[$left]"  # shown on failure
    rm -rf "$tmp"
    [[ $rc -eq 0 && "$after" == "$before" && -z "$left" ]]
}
check "a normal run leaves no QEMU and no log" "" -- normal_run_cleans_up

port_theft_recovers_on_run() {
    local shim_dir steal_token steal_log
    { read -r shim_dir; read -r steal_token; read -r steal_log; } < <(install_port_thief)
    local out_file; out_file=$(mktemp)
    REAL_PYTHON3="$(command -v python3)" STEAL_TOKEN="$steal_token" STEAL_LOG="$steal_log" PATH="$shim_dir:$PATH" \
        shellformation run test -- echo PORT_THEFT_RUN_OK &>"$out_file" &
    local run_pid=$! waited=0 hung=""
    while kill -0 "$run_pid" 2>/dev/null && [[ $waited -lt 60 ]]; do sleep 1; ((++waited)); done
    if kill -0 "$run_pid" 2>/dev/null; then  # bounded: a stolen port left unhandled might never resolve
        hung="yes"
        kill -TERM "$run_pid" 2>/dev/null
        sleep 2
        kill -9 "$run_pid" 2>/dev/null
    fi
    wait "$run_pid" 2>/dev/null
    shellformation stop --all &>/dev/null
    local out stole; out=$(cat "$out_file"); stole=$(cat "$steal_log" 2>/dev/null)
    rm -f "$out_file" "$steal_token" "$steal_log"; rm -rf "$shim_dir"
    echo "hung=$hung waited=${waited}s stole=[$stole]"  # shown on failure
    echo "$out"  # shown on failure
    [[ -z "$hung" ]] && [[ -n "$stole" ]] && grep -qF "PORT_THEFT_RUN_OK" <<< "$out" || return 1
    # "retrying with a new one" is direct proof the retry fired, only demandable on Linux
    ! on_linux || grep -qF "retrying with a new one" <<< "$out"
}

echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "6.3. Ephemeral port theft (run's SSH forward)"
section_seconds=0
check "run survives a stolen hostfwd port" "" -- port_theft_recovers_on_run

stale_key_fails_loudly() {
    mv "$SHELLFORMATION_DATA/keys/vm_key" "$SHELLFORMATION_DATA/keys/vm_key.orig"
    mv "$SHELLFORMATION_DATA/keys/vm_key.pub" "$SHELLFORMATION_DATA/keys/vm_key.pub.orig"
    ssh-keygen -t ed25519 -f "$SHELLFORMATION_DATA/keys/vm_key" -N "" -C "shellformation" -q
    local out_file; out_file=$(mktemp)
    shellformation run test -- true &>"$out_file" &
    local run_pid=$! waited=0 hung=""
    while kill -0 "$run_pid" 2>/dev/null && [[ $waited -lt 60 ]]; do sleep 1; ((++waited)); done
    if kill -0 "$run_pid" 2>/dev/null; then  # bounded: an undetected mismatch would wait forever
        hung="yes"
        kill -TERM "$run_pid" 2>/dev/null
        sleep 2
        kill -9 "$run_pid" 2>/dev/null
    fi
    local rc=0; wait "$run_pid" 2>/dev/null || rc=$?
    mv -f "$SHELLFORMATION_DATA/keys/vm_key.orig" "$SHELLFORMATION_DATA/keys/vm_key"
    mv -f "$SHELLFORMATION_DATA/keys/vm_key.pub.orig" "$SHELLFORMATION_DATA/keys/vm_key.pub"
    shellformation stop --all &>/dev/null
    local out; out=$(cat "$out_file"); rm -f "$out_file"
    echo "hung=$hung rc=$rc waited=${waited}s"  # shown on failure
    echo "$out"  # shown on failure
    [[ -z "$hung" ]] && [[ $rc -ne 0 ]] && grep -qF "rejected our SSH key" <<< "$out"
}

echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "6.4. A key mismatch with the image fails loudly, not an endless wait"
section_seconds=0
check "run against a stale baked-in key gives a clean error" "" -- stale_key_fails_loudly

ram_cpus_apply() {
    local out cpus mem
    out=$(SHELLFORMATION_RAM=4G SHELLFORMATION_CPUS=4 shellformation run test -- sh -c 'nproc; free -m | grep Mem: | tr -s " " | cut -d" " -f2' | tr -d '\r')
    out=$(grep -E '^[0-9]+$' <<< "$out")  # drop run's own status lines
    cpus=$(sed -n 1p <<< "$out"); mem=$(sed -n 2p <<< "$out")
    echo "cpus=$cpus mem=$mem"  # shown on failure
    [[ "$cpus" -eq 4 && "$mem" -gt 3500 ]]
}

echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "7. Env var overrides"
section_seconds=0
check "SHELLFORMATION_RAM/CPUS apply to the guest" "" -- ram_cpus_apply
boot_timeout_fails_with_console() {
    local out rc=0 left
    out=$(SHELLFORMATION_BOOT_TIMEOUT=1 shellformation run test -- true 2>&1) || rc=$?  # 1s: no VM is reachable that fast
    left=$(pgrep -f "$SHELLFORMATION_DATA/images/test.qcow2")
    echo "rc=$rc qemu_left=[$left]"; echo "$out"  # shown on failure
    # the lines after the error must be real guest console output: kernel timestamps or systemd
    [[ $rc -ne 0 && -z "$left" ]] && sed -n '/Last guest console lines:/,$p' <<< "$out" | grep -qE '\[ *[0-9]+\.[0-9]+\]|\[  OK  \]|systemd'
}
check "a boot over SHELLFORMATION_BOOT_TIMEOUT fails, shows the guest console, leaves no QEMU" "" -- boot_timeout_fails_with_console
run_with_bad_boot_timeout() { SHELLFORMATION_BOOT_TIMEOUT=2m shellformation run test -- true; }
check "a non-numeric SHELLFORMATION_BOOT_TIMEOUT is rejected" "must be whole seconds" -- run_with_bad_boot_timeout

nuke_images_empties() {
    make -C "$repo_root" nuke-images SHELLFORMATION_DATA="$SHELLFORMATION_DATA" >/dev/null
    [[ ! -d "$SHELLFORMATION_DATA/images" ]]
}
echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "Nuke"
section_seconds=0
check "make nuke-images empties the images dir" "" -- nuke_images_empties

e2e_summary

on_linux || { echo; warning "On macOS a stolen port breaks nothing, so the port retry code never runs there. Run 'make test' on Linux to test it."; }
