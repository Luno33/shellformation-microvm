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
    for s in SHELLFORMATION_RAM SHELLFORMATION_CPUS SHELLFORMATION_DISK_SIZE -v, --volume -e, --env; do
        grep -qF -- "$s" <<< "$out" || return 1
    done
}

section "0. Setup sanity"
check "--help mentions env vars and flags" "" -- help_has_env_and_flags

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
    [[ -n "$http_pid" ]] && listen=$(lsof -Pan -p "$http_pid" -i tcp -sTCP:LISTEN 2>/dev/null)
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
    local before after rc=0
    before=$(pgrep -f 'http\.server' | sort)
    shellformation build -f "$bad_config" -t build-fail-test &>/dev/null || rc=$?
    after=$(pgrep -f 'http\.server' | sort)
    shellformation rmi build-fail-test &>/dev/null
    echo "rc=$rc before=[$before] after=[$after]"  # shown on failure
    # non-zero rc proves the guest-provisioning-failed path actually ran
    [[ $rc -ne 0 && "$after" == "$before" ]]
}

mime_boundary_collision_cleans_up_tmpdir() {
    local bad_config="$SHELLFORMATION_DATA/mime-collision.cloud-init.yaml"
    printf '#cloud-config\n# reserved boundary, must trigger the check: --SHELLFORMATIONMIMEBOUNDARY\n' > "$bad_config"
    local before after out rc=0
    before=$(find /tmp -maxdepth 1 -name 'tmp.*' 2>/dev/null | sort)  # fails before QEMU starts
    out=$(shellformation build -f "$bad_config" -t mime-fail-test 2>&1) || rc=$?
    after=$(find /tmp -maxdepth 1 -name 'tmp.*' 2>/dev/null | sort)
    shellformation rmi mime-fail-test &>/dev/null
    echo "$out"  # shown on failure
    echo "rc=$rc before=[$before] after=[$after]"  # shown on failure
    [[ $rc -ne 0 ]] && grep -qF "reserved MIME boundary" <<< "$out" && [[ "$after" == "$before" ]]
}

echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "3. Build-failure cleanup"
section_seconds=0
check "failed build leaves no orphaned seed server" "" -- seed_server_cleaned_up_after_failure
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
section "6. Instance management"
section_seconds=0
t0=$(date +%s)
bg_pids=()
for i in 1 2; do shellformation run test -- sleep 120 & bg_pids+=("$!"); done
n=0
for _ in $(seq 30); do
    n=$(shellformation list | tail -n +2 | grep -c .)
    [[ "$n" -eq 2 ]] && break
    sleep 1
done
test_seconds=$(( $(date +%s) - t0 ))
section_seconds=$((section_seconds + test_seconds))
total_seconds=$((total_seconds + test_seconds))
[[ "$n" -eq 2 ]] && record_pass "two concurrent instances listed" || record_fail "two concurrent instances listed" "saw $n instance(s)"
id1=$(shellformation list | tail -n +2 | awk 'NR==1{print $1}')
id2=$(shellformation list | tail -n +2 | awk 'NR==2{print $1}')
check "ssh reaches a running instance" "SSH_OK" -- shellformation ssh "$id1" echo SSH_OK
hostfwd_binds_loopback_only() {
    local id="$1" pid listen
    pid=$(cut -f1 "$SHELLFORMATION_DATA/instances/${id}.state")
    listen=$(lsof -Pan -p "$pid" -i tcp -sTCP:LISTEN 2>/dev/null)
    echo "pid=$pid listen=[$listen]"  # shown on failure
    grep -q '127\.0\.0\.1:' <<< "$listen" && ! grep -qE '(\*|0\.0\.0\.0):' <<< "$listen"
}
check "ssh hostfwd binds loopback only" "" -- hostfwd_binds_loopback_only "$id1"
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

run_interrupt_during_boot_cleans_up() {
    local before after run_pid
    before=$(find /tmp -maxdepth 1 -name 'tmp.*' 2>/dev/null | sort)
    shellformation run test -- sleep 120 &>/dev/null &
    run_pid=$!
    sleep 1  # land inside the boot-wait loop, before SSH is reachable
    kill -TERM "$run_pid" 2>/dev/null  # SIGINT is ignored for a script's own background jobs
    wait "$run_pid" 2>/dev/null
    after=$(find /tmp -maxdepth 1 -name 'tmp.*' 2>/dev/null | sort)
    echo "before=[$before] after=[$after]"  # shown on failure
    [[ "$after" == "$before" ]]
}

echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "6.2. Interrupting run mid-boot cleans up"
section_seconds=0
check "Ctrl-C during boot-wait leaves no orphaned qemu_log" "" -- run_interrupt_during_boot_cleans_up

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

nuke_images_empties() {
    make -C "$repo_root" nuke-images SHELLFORMATION_DATA="$SHELLFORMATION_DATA" >/dev/null
    [[ ! -d "$SHELLFORMATION_DATA/images" ]]
}
echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "Nuke"
section_seconds=0
check "make nuke-images empties the images dir" "" -- nuke_images_empties

e2e_summary
