#!/usr/bin/env bash
# End-to-end release check. Needs QEMU/KVM and network access.
# Runs against an isolated SHELLFORMATION_DATA under /tmp, real ~/.shellformation is untouched
# except for read-only copies of already-downloaded base artifacts, to keep this fast.
set -uo pipefail  # no -e: a failed check should not abort the rest of the suite

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
real_images="$HOME/.shellformation/images"
export SHELLFORMATION_DATA="/tmp/shellformation-tests-$(date +%s)-$$"

shellformation() { "$repo_root/shellformation.sh" "$@"; }

pass=0
fail=0

record_pass() { echo "OK   $1"; pass=$((pass + 1)); }
record_fail() { echo "FAIL $1"; printf '%s\n' "$2" | sed 's/^/       /'; fail=$((fail + 1)); }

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

echo "== 0. Setup sanity =="
check "--help mentions env vars and flags" "" -- help_has_env_and_flags

echo "== 1. Build =="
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

echo "== 2. Corrupted-download retry =="
kernel_file=$(ls "$SHELLFORMATION_DATA"/images/*-vmlinuz-generic 2>/dev/null | head -1)
if [[ -n "$kernel_file" ]]; then
    truncate -s 1K "$kernel_file"
    check "self-heals a corrupt cached artifact" "" -- self_heals_corrupt_download
    shellformation rmi corrupt-test &>/dev/null
else
    record_fail "self-heals a corrupt cached artifact" "no cached kernel file found to corrupt"
fi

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

echo "== 3. Run, default entrypoint =="
# absolute /home/dev paths, not ~: ~ expands against this script's own $HOME, not the guest's
check "opencode --version prints a version" "" -- prints_a_version opencode /home/dev/.opencode/bin/opencode
check "pi --version prints a version" "" -- prints_a_version pi /home/dev/.local/bin/pi
check "claude --version prints a version" "" -- prints_a_version claude-code /home/dev/.local/bin/claude
check "opencode entrypoint execs the right binary" "" -- entrypoint_execs opencode .opencode/bin/opencode
check "pi entrypoint execs the right binary" "" -- entrypoint_execs pi .local/bin/pi
check "claude-code entrypoint execs the right binary" "" -- entrypoint_execs claude-code .local/bin/claude

echo "== 4. Generic run flags (opencode) =="
check "-v mounts read-write" "WRITE_OK" -- shellformation run opencode -v /tmp/sf-test-rw:/data -- sh -c 'touch /data/test-rw && echo WRITE_OK || echo WRITE_FAILED_BAD'
check "--volume :ro blocks writes" "WRITE_BLOCKED_OK" -- shellformation run opencode --volume /tmp/sf-test-ro:/ro:ro -- sh -c 'touch /ro/test && echo WRITE_SUCCEEDED_BAD || echo WRITE_BLOCKED_OK'
check "-e sets guest env" "MY_VAR=hello" -- shellformation run opencode -e MY_VAR=hello -- sh -c 'echo "MY_VAR=$MY_VAR"'
check "--env long form" "MY_VAR=hello" -- shellformation run opencode --env MY_VAR=hello -- sh -c 'echo "MY_VAR=$MY_VAR"'
check "cmd override with --" "shellformation.sh" -- shellformation run opencode -- ls -la
check "cmd override without --" "shellformation.sh" -- shellformation run opencode ls -la
check "-v bad spec rejected" "need <host>:<guest>[:ro]" -- shellformation run opencode -v onlyonefield
check "-e bad spec (no =) rejected" "need KEY=VALUE" -- shellformation run opencode -e NOEQUALSSIGN
check "-e bad spec (bad name) rejected" "need KEY=VALUE" -- shellformation run opencode -e 1BADNAME=x

echo "== 5. Instance management =="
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

ram_cpus_apply() {
    local out cpus mem
    # dollar-free guest script: avoids escaping $ across the local shell / SSH / remote sh layers
    out=$(SHELLFORMATION_RAM=4G SHELLFORMATION_CPUS=4 shellformation run opencode -- sh -c 'nproc; free -m | grep Mem: | tr -s " " | cut -d" " -f2' | tr -d '\r')
    out=$(grep -E '^[0-9]+$' <<< "$out")  # drop run's own "Starting VM"/"Stopping" status lines, keep only the numbers
    cpus=$(sed -n 1p <<< "$out"); mem=$(sed -n 2p <<< "$out")
    echo "cpus=$cpus mem=$mem"  # printed so a failure shows the parsed values instead of a blank line
    [[ "$cpus" -eq 4 && "$mem" -gt 3500 ]]
}

echo "== 6. Env var overrides =="
check "SHELLFORMATION_RAM/CPUS apply to the guest" "" -- ram_cpus_apply

echo "== 8. Per-tool config files land, with the expected content =="
# run's own exit code is always 0 (see cmd_run's trailing "|| true"), so each check must echo its own CONFIG_OK/CONFIG_BAD marker rather than rely on exit status
check "opencode config content" "CONFIG_OK" -- shellformation run opencode -- sh -c 'grep -qF "10.0.2.2:8080" ~/.config/opencode/opencode.jsonc && grep -qF "opencode" ~/.config/opencode/tui.jsonc && echo CONFIG_OK || echo CONFIG_BAD'
check "pi config content" "CONFIG_OK" -- shellformation run pi -- sh -c 'grep -qF "10.0.2.2:8080" ~/.pi/agent/models.json && grep -qF "llama-cpp" ~/.pi/agent/settings.json && echo CONFIG_OK || echo CONFIG_BAD'
check "claude-code config content" "CONFIG_OK" -- shellformation run claude-code -- sh -c 'grep -qF "DISABLE_TELEMETRY" ~/.claude/settings.json && echo CONFIG_OK || echo CONFIG_BAD'

nuke_images_empties() {
    make -C "$repo_root" nuke-images SHELLFORMATION_DATA="$SHELLFORMATION_DATA" >/dev/null
    [[ ! -d "$SHELLFORMATION_DATA/images" ]]
}

echo "== Nuke =="
check "make nuke-images empties the images dir" "" -- nuke_images_empties

echo
echo "$pass passed, $fail failed"
[[ $fail -eq 0 ]]
