#!/usr/bin/env bash
# End-to-end release check. Needs QEMU/KVM and network access.
# Runs against an isolated SHELLFORMATION_DATA under /tmp, real ~/.shellformation is untouched
# except for read-only copies of already-downloaded base artifacts, to keep this fast.
set -uo pipefail  # no -e: a failed check should not abort the rest of the suite

# TUI helpers
BLUE="\033[1;34m"
YELLOW="\033[1;33m"
RED="\033[1;31m"
GREEN="\033[1;32m"
BOLD="\033[1m"
RESET="\033[0m"

title()   { echo -e "\n${BLUE}█${RESET} ${BOLD}$(tr '[:lower:]' '[:upper:]' <<< "$1")${RESET}\n"; }
section() { echo -e "\n${BLUE}▌${RESET} $1\n"; }
subsection() { echo -e "\n${BLUE}*${RESET} $1\n"; }
info()    { echo -e "${BLUE}[i]${RESET} $1"; }
warning() { echo -e "${YELLOW}[!]${RESET} $1"; }
error()   { echo -e "${RED}[x]${RESET} $1"; }
success() { echo -e "${GREEN}[v]${RESET} $1"; }
hr()      { echo -e "${BLUE}$(printf -- '─%.0s' $(seq 1 50))${RESET}"; }

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
real_images="$HOME/.shellformation/images"
export SHELLFORMATION_DATA="/tmp/shellformation-tests-$(date +%s)-$$"

shellformation() { "$repo_root/shellformation.sh" "$@"; }

pass=0
fail=0

record_pass() { success "OK   $1"; pass=$((pass + 1)); }
record_fail() { error "FAIL $1"; printf '%s\n' "$2" | sed 's/^/       /'; fail=$((fail + 1)); }

# check <label> <expected substring, or "" to only require exit 0> -- <command...>
check() {
    local label="$1" want="$2"
    shift 2; [[ "${1:-}" == "--" ]] && shift
    local got rc=0
    got="$("$@" 2>&1)" || rc=$?
    if [[ -n "$want" ]]; then
        grep -qF -- "$want" <<< "$got" && record_pass "$label" || record_fail "$label" "$got"
    else
        [[ $rc -eq 0 ]] && record_pass "$label" || record_fail "$label" "$got"
    fi
}

cleanup() {
    shellformation stop --all &>/dev/null || true
    rm -rf "$SHELLFORMATION_DATA"
}
trap cleanup EXIT

mkdir -p "$SHELLFORMATION_DATA/images"
if [[ -d "$real_images" ]]; then
    shopt -s nullglob  # a non-matching glob below expands to nothing instead of its own literal text
    for f in "$real_images"/noble-server-cloudimg-*.img "$real_images"/*-vmlinuz-generic "$real_images"/*-initrd-generic; do
        cp -n "$f" "$SHELLFORMATION_DATA/images/"
    done
    shopt -u nullglob
fi

help_has_env_and_flags() {
    local out; out=$(shellformation --help)
    for s in SHELLFORMATION_RAM SHELLFORMATION_CPUS SHELLFORMATION_DISK_SIZE -v, --volume -e, --env; do
        grep -qF -- "$s" <<< "$out" || return 1
    done
}

title "end-to-end tests"

echo "A set of tests to make sure the project works. It'll take some minutes."
echo "Time to go grab a coffee."

section "0. Setup sanity"
check "--help mentions env vars and flags" "" -- help_has_env_and_flags

section "0.1. Path traversal in rmi/stop/ssh ids rejected"
check "rmi rejects path traversal tag" "Bad image name" -- shellformation rmi '../../../../tmp/should-not-be-touched'
check "stop rejects path traversal id" "Bad image name" -- shellformation stop '../../../../tmp/should-not-be-touched'
check "ssh rejects path traversal id" "Bad image name" -- shellformation ssh '../../../../tmp/should-not-be-touched' echo hi

data_dir_self_heals_to_owner_only() {
    chmod 755 "$SHELLFORMATION_DATA"  # force it loose first, so this proves the self-heal, not a lucky ambient umask
    shellformation --help &>/dev/null
    local mode; mode="$(stat -c '%a' "$SHELLFORMATION_DATA" 2>/dev/null || stat -f '%Lp' "$SHELLFORMATION_DATA")"
    echo "mode=$mode"  # printed so a failure shows the actual mode instead of a blank line
    [[ "$mode" == "700" ]]
}

section "0.2. Data directory is owner-only, self-heals if loose"
check "SHELLFORMATION_DATA ends up mode 700" "" -- data_dir_self_heals_to_owner_only

section "1. Build"
for tag in opencode pi claude-code; do
    check "build $tag" "Done, " -- shellformation build -f "$repo_root/examples/$tag.cloud-init.yaml"
done
images_has_all_three() {
    local out; out=$(shellformation images)
    for t in opencode pi claude-code; do grep -q "^$t " <<< "$out" || return 1; done
}
check "images lists all three" "" -- images_has_all_three
check "rebuild without rmi refuses" "to rebuild" -- shellformation build -f "$repo_root/examples/pi.cloud-init.yaml"
check "build -t override" "Done, " -- shellformation build -f "$repo_root/examples/pi.cloud-init.yaml" -t pi-tag-test
shellformation rmi pi-tag-test &>/dev/null

self_heals_corrupt_download() {
    local out rc=0
    out=$(shellformation build -f "$repo_root/examples/opencode.cloud-init.yaml" -t corrupt-test 2>&1) || rc=$?
    echo "$out"  # printed so a failure shows the actual build output instead of a blank line
    [[ $rc -eq 0 ]] && grep -qF "Checksum mismatch" <<< "$out" && grep -qF "Done, " <<< "$out"
}

# pgrep -f 'http\.server' alone would match any unrelated process on the host with that
# substring in its command line, not necessarily the one our own build just started
descendants_of() {
    local pid="$1" child
    for child in $(pgrep -P "$pid" 2>/dev/null); do
        echo "$child"
        descendants_of "$child"
    done
}

seed_server_binds_loopback_only() {
    (shellformation build -f "$repo_root/examples/opencode.cloud-init.yaml" -t bind-test &>/dev/null) &
    local build_pid=$! http_pid="" listen pid
    for _ in $(seq 30); do
        for pid in $(descendants_of "$build_pid"); do
            ps -p "$pid" -o args= 2>/dev/null | grep -q 'http\.server' && { http_pid="$pid"; break 2; }
        done
        sleep 1
    done
    [[ -n "$http_pid" ]] && listen=$(lsof -Pan -p "$http_pid" -i tcp -sTCP:LISTEN 2>/dev/null)
    echo "http_pid=$http_pid listen=[$listen]"  # printed so a failure shows the actual bind address
    wait "$build_pid" 2>/dev/null
    shellformation rmi bind-test &>/dev/null
    [[ -n "$http_pid" ]] && grep -q '127\.0\.0\.1:' <<< "$listen" && ! grep -qE '(\*|0\.0\.0\.0):' <<< "$listen"
}

section "1.1. Seed server network binding"
check "cloud-init seed server binds loopback only" "" -- seed_server_binds_loopback_only

# Rebuilds every PATH dir that has gpg as a copy of symlinks to everything else in it, so gpg alone goes missing, prints the copies' root then the new PATH for the caller to read and clean up.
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
    out=$(PATH="$stripped_path" shellformation build -f "$repo_root/examples/opencode.cloud-init.yaml" -t gpg-missing-test 2>&1)
    shellformation rmi gpg-missing-test &>/dev/null
    rm -rf "$copies_root"
    echo "$out"  # printed so a failure shows the actual build output instead of a blank line
    grep -qF "gpg is not installed" <<< "$out" && grep -qF "Done, " <<< "$out"
}

section "1.2. GPG signature check on Ubuntu's checksums"
check "build warns and still succeeds when gpg is hidden from PATH" "" -- gpg_missing_warns_and_still_builds

section "2. Corrupted-download retry"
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
    echo "rc=$rc before=[$before] after=[$after]"  # printed so a failure shows what, if anything, leaked
    # rc must be non-zero: this only proves cleanup if the guest-provisioning-failed exit path actually ran
    [[ $rc -ne 0 && "$after" == "$before" ]]
}

mime_boundary_collision_cleans_up_tmpdir() {
    local bad_config="$SHELLFORMATION_DATA/mime-collision.cloud-init.yaml"
    printf '#cloud-config\n# reserved boundary, must trigger the check: --SHELLFORMATIONMIMEBOUNDARY\n' > "$bad_config"
    local before after out rc=0
    # this exit path fires before QEMU or the seed server ever starts, so tmpdir leakage is the only signal
    before=$(find /tmp -maxdepth 1 -name 'tmp.*' 2>/dev/null | sort)
    out=$(shellformation build -f "$bad_config" -t mime-fail-test 2>&1) || rc=$?
    after=$(find /tmp -maxdepth 1 -name 'tmp.*' 2>/dev/null | sort)
    shellformation rmi mime-fail-test &>/dev/null
    echo "$out"  # printed so a failure shows the actual build output instead of a blank line
    echo "rc=$rc before=[$before] after=[$after]"  # printed so a failure shows what, if anything, leaked
    # an explicit `exit 1` here keeps rc=1 even if the trap itself errors, so rc alone can't prove cleanup ran
    [[ $rc -ne 0 ]] && grep -qF "reserved MIME boundary" <<< "$out" && [[ "$after" == "$before" ]]
}

section "3. Build-failure cleanup"
check "failed build leaves no orphaned seed server" "" -- seed_server_cleaned_up_after_failure
check "MIME boundary collision cleans up its tmpdir" "" -- mime_boundary_collision_cleans_up_tmpdir

prints_a_version() {
    local tag="$1" bin="$2" out
    out=$(shellformation run "$tag" -- "$bin" --version) || return 1
    echo "$out"  # printed so a failure shows the actual output instead of a blank line
    grep -qE '[0-9]+\.[0-9]+' <<< "$out"  # require real version-like output, not just exit 0
}
entrypoint_execs() {
    local tag="$1" want="$2" script
    script=$(shellformation run "$tag" -- cat /etc/shellformation/entrypoint) || return 1
    echo "$script"  # printed so a failure shows the actual entrypoint instead of a blank line
    grep -qF -- "$want" <<< "$script"
}

section "4. Run, default entrypoint"
# absolute /home/dev paths, not ~: ~ expands against this script's own $HOME, not the guest
check "opencode --version prints a version" "" -- prints_a_version opencode /home/dev/.opencode/bin/opencode
check "pi --version prints a version" "" -- prints_a_version pi /home/dev/.local/bin/pi
check "claude --version prints a version" "" -- prints_a_version claude-code /home/dev/.local/bin/claude
check "opencode entrypoint execs the right binary" "" -- entrypoint_execs opencode .opencode/bin/opencode
check "pi entrypoint execs the right binary" "" -- entrypoint_execs pi .local/bin/pi
check "claude-code entrypoint execs the right binary" "" -- entrypoint_execs claude-code .local/bin/claude

section "5. Generic run flags (opencode)"
check "-v mounts read-write" "WRITE_OK" -- shellformation run opencode -v /tmp/sf-test-rw:/data -- sh -c 'touch /data/test-rw && echo WRITE_OK || echo WRITE_FAILED_BAD'
check "--volume :ro blocks writes" "WRITE_BLOCKED_OK" -- shellformation run opencode --volume /tmp/sf-test-ro:/ro:ro -- sh -c 'touch /ro/test && echo WRITE_SUCCEEDED_BAD || echo WRITE_BLOCKED_OK'
check "-e sets guest env" "MY_VAR=hello" -- shellformation run opencode -e MY_VAR=hello -- sh -c 'echo "MY_VAR=$MY_VAR"'
check "--env long form" "MY_VAR=hello" -- shellformation run opencode --env MY_VAR=hello -- sh -c 'echo "MY_VAR=$MY_VAR"'
check "cmd override with --" "shellformation.sh" -- shellformation run opencode -- ls -la
check "cmd override without --" "shellformation.sh" -- shellformation run opencode ls -la
check "-v bad spec rejected" "need <host>:<guest>[:ro]" -- shellformation run opencode -v onlyonefield
check "-e bad spec (no =) rejected" "need KEY=VALUE" -- shellformation run opencode -e NOEQUALSSIGN
check "-e bad spec (bad name) rejected" "need KEY=VALUE" -- shellformation run opencode -e 1BADNAME=x

section "5.1. Paths with a single quote are escaped, not injected, for the guest shell"
mount_path_with_quote_is_escaped() {
    local host_dir="/tmp/sf-quote's-dir"
    mkdir -p "$host_dir"
    shellformation run opencode -v "$host_dir:/data" -- sh -c 'touch /data/marker && echo MOUNT_QUOTE_OK || echo MOUNT_QUOTE_BAD'
}
check "-v host path with a single quote mounts safely" "MOUNT_QUOTE_OK" -- mount_path_with_quote_is_escaped

working_directory_with_quote_is_escaped() {
    local dir="/tmp/sf-quote's-cwd"
    mkdir -p "$dir"
    (cd "$dir" && shellformation run opencode -- pwd)
}
check "working directory with a single quote is preserved" "/tmp/sf-quote's-cwd" -- working_directory_with_quote_is_escaped

section "6. Instance management"
for i in 1 2; do shellformation run opencode -- sleep 120 & done
n=0
for _ in $(seq 30); do
    n=$(shellformation list | tail -n +2 | grep -c .)
    [[ "$n" -eq 2 ]] && break
    sleep 1
done
[[ "$n" -eq 2 ]] && record_pass "two concurrent instances listed" || record_fail "two concurrent instances listed" "saw $n instance(s)"
id1=$(shellformation list | tail -n +2 | awk 'NR==1{print $1}')
id2=$(shellformation list | tail -n +2 | awk 'NR==2{print $1}')
check "ssh reaches a running instance" "SSH_OK" -- shellformation ssh "$id1" echo SSH_OK
hostfwd_binds_loopback_only() {
    local id="$1" pid listen
    pid=$(cut -f1 "$SHELLFORMATION_DATA/instances/${id}.state")
    listen=$(lsof -Pan -p "$pid" -i tcp -sTCP:LISTEN 2>/dev/null)
    echo "pid=$pid listen=[$listen]"  # printed so a failure shows the actual bind address
    grep -q '127\.0\.0\.1:' <<< "$listen" && ! grep -qE '(\*|0\.0\.0\.0):' <<< "$listen"
}
check "ssh hostfwd binds loopback only" "" -- hostfwd_binds_loopback_only "$id1"
shellformation stop "$id1" &>/dev/null
stops_only_target() {
    local stopped="$1" survivor="$2" listed
    listed=$(shellformation list | tail -n +2 | awk '{print $1}')
    echo "$listed"  # printed so a failure shows who's actually still listed instead of a blank line
    ! grep -qx "$stopped" <<< "$listed" && grep -qx "$survivor" <<< "$listed"
}
check "stop <id> stops just that one" "" -- stops_only_target "$id1" "$id2"
shellformation stop --all &>/dev/null
n=$(shellformation list | tail -n +2 | grep -c .)
[[ "$n" -eq 0 ]] && record_pass "stop --all stops the rest" || record_fail "stop --all stops the rest" "saw $n instance(s) still running"

# empty file fails the read itself, not kill -0, unlike the dead-pid checks in section 6
ssh_on_empty_state_file_is_clean() {
    local id="ghost-ssh-$$" out rc=0
    : > "$SHELLFORMATION_DATA/instances/$id.state"
    out=$(shellformation ssh "$id" echo hi 2>&1) || rc=$?
    echo "$out"  # printed so a failure shows the actual output instead of a blank line
    [[ $rc -ne 0 ]] && grep -qF "is not running" <<< "$out" && [[ ! -f "$SHELLFORMATION_DATA/instances/$id.state" ]]
}
list_skips_empty_state_file_cleanly() {
    local id="ghost-list-$$" out
    : > "$SHELLFORMATION_DATA/instances/$id.state"
    out=$(shellformation list 2>&1)
    echo "$out"  # printed so a failure shows the actual listing instead of a blank line
    ! grep -q "^$id " <<< "$out" && [[ ! -f "$SHELLFORMATION_DATA/instances/$id.state" ]]
}
stop_on_empty_state_file_is_clean() {
    local id="ghost-stop-$$" out rc=0
    : > "$SHELLFORMATION_DATA/instances/$id.state"
    out=$(shellformation stop "$id" 2>&1) || rc=$?
    echo "$out"  # printed so a failure shows the actual output instead of a blank line
    [[ $rc -eq 0 ]] && grep -qF "Cleaned stale" <<< "$out" && [[ ! -f "$SHELLFORMATION_DATA/instances/$id.state" ]]
}

section "6.1. Empty/vanished state files are handled cleanly, no raw shell errors"
check "ssh on an empty state file gives a clean error" "" -- ssh_on_empty_state_file_is_clean
check "list skips an empty state file cleanly" "" -- list_skips_empty_state_file_cleanly
check "stop on an empty state file cleans up quietly" "" -- stop_on_empty_state_file_is_clean

run_interrupt_during_boot_cleans_up() {
    local before after run_pid
    before=$(find /tmp -maxdepth 1 -name 'tmp.*' 2>/dev/null | sort)
    shellformation run opencode -- sleep 120 &>/dev/null &
    run_pid=$!
    sleep 1  # land inside the boot-wait loop, well before SSH is reachable
    kill -INT "$run_pid" 2>/dev/null
    wait "$run_pid" 2>/dev/null
    after=$(find /tmp -maxdepth 1 -name 'tmp.*' 2>/dev/null | sort)
    echo "before=[$before] after=[$after]"  # printed so a failure shows what, if anything, leaked
    [[ "$after" == "$before" ]]
}

section "6.2. Interrupting run mid-boot cleans up"
check "Ctrl-C during boot-wait leaves no orphaned qemu_log" "" -- run_interrupt_during_boot_cleans_up

ram_cpus_apply() {
    local out cpus mem
    # dollar-free guest script: avoids escaping $ across the local shell / SSH / remote sh layers
    out=$(SHELLFORMATION_RAM=4G SHELLFORMATION_CPUS=4 shellformation run opencode -- sh -c 'nproc; free -m | grep Mem: | tr -s " " | cut -d" " -f2' | tr -d '\r')
    out=$(grep -E '^[0-9]+$' <<< "$out")  # drop run's own "Starting VM"/"Stopping" status lines, keep only the numbers
    cpus=$(sed -n 1p <<< "$out"); mem=$(sed -n 2p <<< "$out")
    echo "cpus=$cpus mem=$mem"  # printed so a failure shows the parsed values instead of a blank line
    [[ "$cpus" -eq 4 && "$mem" -gt 3500 ]]
}

section "7. Env var overrides"
check "SHELLFORMATION_RAM/CPUS apply to the guest" "" -- ram_cpus_apply

section "8. Per-tool config files land, with the expected content"
# run's own exit code is always 0 (see cmd_run's trailing "|| true"), so each check must echo its own CONFIG_OK/CONFIG_BAD marker rather than rely on exit status
check "opencode config content" "CONFIG_OK" -- shellformation run opencode -- sh -c 'grep -qF "10.0.2.2:8080" ~/.config/opencode/opencode.jsonc && grep -qF "opencode" ~/.config/opencode/tui.jsonc && echo CONFIG_OK || echo CONFIG_BAD'
check "pi config content" "CONFIG_OK" -- shellformation run pi -- sh -c 'grep -qF "10.0.2.2:8080" ~/.pi/agent/models.json && grep -qF "llama-cpp" ~/.pi/agent/settings.json && echo CONFIG_OK || echo CONFIG_BAD'
check "claude-code config content" "CONFIG_OK" -- shellformation run claude-code -- sh -c 'grep -qF "DISABLE_TELEMETRY" ~/.claude/settings.json && echo CONFIG_OK || echo CONFIG_BAD'

nuke_images_empties() {
    make -C "$repo_root" nuke-images SHELLFORMATION_DATA="$SHELLFORMATION_DATA" >/dev/null
    [[ ! -d "$SHELLFORMATION_DATA/images" ]]
}

section "Nuke"
check "make nuke-images empties the images dir" "" -- nuke_images_empties

echo
hr
if [[ $fail -eq 0 ]]; then success "$pass passed, $fail failed"; else error "$pass passed, $fail failed"; fi
hr
[[ $fail -eq 0 ]]
