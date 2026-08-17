#!/usr/bin/env bash
# Checks opencode, pi and claude-code still build and work. Slower than e2e.sh's check.
# Needs QEMU/KVM and network. Isolated SHELLFORMATION_DATA under /tmp, real one untouched.
# Cleanup trap can't catch SIGKILL, a bash limitation, not a bug.
set -uo pipefail  # no -e, a failed check should not abort the rest of the suite

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/e2e_helpers.sh"
e2e_setup

title "examples test suite"
echo "Builds opencode, pi, and claude-code for real and checks they still work."
echo "Slower than the framework suite. Time to go grab a coffee."

section "1. Build the published examples"
for tag in opencode pi claude-code; do
    check "build $tag" "Done, " -- shellformation build -f "$repo_root/examples/$tag.cloud-init.yaml"
done

prints_a_version() {
    local tag="$1" bin="$2" out
    out=$(shellformation run "$tag" -- "$bin" --version) || return 1
    echo "$out"  # shown on failure
    grep -qE '[0-9]+\.[0-9]+' <<< "$out"  # require real version-like output
}
entrypoint_execs() {
    local tag="$1" want="$2" script
    script=$(shellformation run "$tag" -- cat /etc/shellformation/entrypoint) || return 1
    echo "$script"  # shown on failure
    grep -qF -- "$want" <<< "$script"
}

echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "2. Each example produces a real version and execs the right binary"
section_seconds=0
# absolute path, not ~, which would expand to this script's own home
check "opencode --version prints a version" "" -- prints_a_version opencode /home/dev/.opencode/bin/opencode
check "pi --version prints a version" "" -- prints_a_version pi /home/dev/.local/bin/pi
check "claude --version prints a version" "" -- prints_a_version claude-code /home/dev/.local/bin/claude
check "opencode entrypoint execs the right binary" "" -- entrypoint_execs opencode .opencode/bin/opencode
check "pi entrypoint execs the right binary" "" -- entrypoint_execs pi .local/bin/pi
check "claude-code entrypoint execs the right binary" "" -- entrypoint_execs claude-code .local/bin/claude

echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "3. Per-tool config files land, with the expected content"
section_seconds=0
# run always exits 0, so each check echoes its own CONFIG_OK or CONFIG_BAD marker
check "opencode config content" "CONFIG_OK" -- shellformation run opencode -- sh -c 'grep -qF "10.0.2.2:8080" ~/.config/opencode/opencode.jsonc && grep -qF "opencode" ~/.config/opencode/tui.jsonc && echo CONFIG_OK || echo CONFIG_BAD'
check "pi config content" "CONFIG_OK" -- shellformation run pi -- sh -c 'grep -qF "10.0.2.2:8080" ~/.pi/agent/models.json && grep -qF "llama-cpp" ~/.pi/agent/settings.json && echo CONFIG_OK || echo CONFIG_BAD'
check "claude-code config content" "CONFIG_OK" -- shellformation run claude-code -- sh -c 'grep -qF "DISABLE_TELEMETRY" ~/.claude/settings.json && echo CONFIG_OK || echo CONFIG_BAD'

nuke_images_empties() {
    make -C "$repo_root" nuke-images SHELLFORMATION_DATA="$SHELLFORMATION_DATA" >/dev/null
    [[ ! -d "$SHELLFORMATION_DATA/images" ]]
}
echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
section "Nuke"
section_seconds=0
check "make nuke-images empties the images dir" "" -- nuke_images_empties

e2e_summary
