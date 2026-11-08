# Shared helpers, sourced by e2e.sh and e2e_examples.sh, not run directly.

BLUE="\033[1;34m"
YELLOW="\033[1;33m"
RED="\033[1;31m"
GREEN="\033[1;32m"
BOLD="\033[1m"
DIM="\033[2m"
RESET="\033[0m"

title()   { echo -e "\n${BLUE}█${RESET} ${BOLD}$(tr '[:lower:]' '[:upper:]' <<< "$1")${RESET}\n"; }
section() { echo -e "\n${BLUE}▌${RESET} $1\n"; }
subsection() { echo -e "\n${BLUE}*${RESET} $1\n"; }
info()    { echo -e "${BLUE}[i]${RESET} $1"; }
warning() { echo -e "${YELLOW}[!]${RESET} $1"; }
error()   { echo -e "${RED}[x]${RESET} $1"; }
success() { echo -e "${GREEN}[v]${RESET} $1"; }
hr()      { echo -e "${BLUE}$(printf -- '─%.0s' $(seq 1 50))${RESET}"; }

format_duration() { local s=$1; (( s >= 60 )) && printf '%dm%02ds' $((s / 60)) $((s % 60)) || printf '%ds' "$s"; }

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
real_images="$HOME/.shellformation/images"

shellformation() { "$repo_root/shellformation.sh" "$@"; }

on_linux() { [[ "$(uname -s)" == "Linux" ]]; }

# TCP addresses process $1 listens on. ss on Linux (lsof is often missing there), lsof on macOS (no ss there).
listen_addresses() {
    if on_linux; then
        ss -Hltnp | grep "pid=$1," | awk '{print $4}'  # $4: local address, $5 is always 0.0.0.0:*
    else
        lsof -Pan -p "$1" -i tcp -sTCP:LISTEN 2>/dev/null
    fi
}

# Spawns "$@" under a real pty and prints every raw byte it wrote to the terminal, unlike a plain $(...) capture.
run_under_pty() {
    TERM=xterm-256color python3 - "$@" <<'PYEOF'
import os, pty, subprocess, select, sys
master, slave = pty.openpty()
p = subprocess.Popen(sys.argv[1:], stdin=slave, stdout=slave, stderr=slave, close_fds=True)
os.close(slave)
data = b""
while True:
    r, _, _ = select.select([master], [], [], 1.0)
    if master in r:
        try:
            chunk = os.read(master, 65536)
        except OSError:
            break
        if not chunk:
            break
        data += chunk
    elif p.poll() is not None:
        break
p.wait()
sys.stdout.buffer.write(data)
PYEOF
}

# Reaps leftovers from a SIGKILLed run, tells dead apart from still-running by PID.
reap_stale_runs() {
    local dir pid
    for dir in /tmp/shellformation-tests-*; do
        [[ -d "$dir" && "$dir" != "${SHELLFORMATION_DATA:-}" ]] || continue
        pid="${dir##*-}"
        [[ "$pid" =~ ^[0-9]+$ ]] || continue
        kill -0 "$pid" 2>/dev/null && continue  # still alive, leave it alone
        info "Reaping stale test run: $dir"
        SHELLFORMATION_DATA="$dir" shellformation stop --all &>/dev/null
        rm -rf "$dir"
    done
}

pass=0
fail=0
# three running counters in seconds: this check, this section, the whole suite
test_seconds=0
section_seconds=0
total_seconds=0

record_pass() { success "OK   ${DIM}[$(printf '%6s' "$(format_duration "$test_seconds")")]${RESET} $1"; pass=$((pass + 1)); }
record_fail() { error "FAIL ${DIM}[$(printf '%6s' "$(format_duration "$test_seconds")")]${RESET} $1"; printf '%s\n' "$2" | sed 's/^/       /'; fail=$((fail + 1)); }

# check <label> <expected substring, or "" to only require exit 0> -- <command...>
check() {
    local label="$1" want="$2"
    shift 2; [[ "${1:-}" == "--" ]] && shift
    local got rc=0 start
    start=$(date +%s)
    got="$("$@" 2>&1)" || rc=$?
    test_seconds=$(( $(date +%s) - start ))
    section_seconds=$((section_seconds + test_seconds))
    total_seconds=$((total_seconds + test_seconds))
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

# e2e_setup: call once, right after sourcing this file
e2e_setup() {
    reap_stale_runs
    export SHELLFORMATION_DATA="/tmp/shellformation-tests-$(date +%s)-$$"
    trap cleanup EXIT
    mkdir -p "$SHELLFORMATION_DATA/images"
    if [[ -d "$real_images" ]]; then
        shopt -s nullglob  # empty glob expands to nothing, not its literal text
        for f in "$real_images"/noble-server-cloudimg-*.img "$real_images"/*-vmlinuz-generic "$real_images"/*-initrd-generic; do
            cp -n "$f" "$SHELLFORMATION_DATA/images/"
        done
        shopt -u nullglob
    fi
}

# e2e_summary: call once, at the very end of each suite
e2e_summary() {
    echo -e "${DIM}Section took $(format_duration "$section_seconds")${RESET}"
    echo
    hr
    if [[ $fail -eq 0 ]]; then success "$pass passed, $fail failed"; else error "$pass passed, $fail failed"; fi
    info "total time: $(format_duration "$total_seconds")"
    hr
    [[ $fail -eq 0 ]]
}
