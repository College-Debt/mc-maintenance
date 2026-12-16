# shellcheck shell=sh

STOP_REQUESTED=0
SLEEP_PID=""

log() {
    printf '[%s] %s\n' "$(date +'%Y-%m-%d %H:%M:%S %Z')" "$*"
}

is_true() {
    _val="$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')"
    case "$_val" in
        1|true|yes|on) return 0 ;;
        *) return 1 ;;
    esac
}

file_sha256() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | cut -d' ' -f1
    else
        shasum -a 256 "$1" | cut -d' ' -f1
    fi
}

# Parse an ISO-8601 UTC timestamp (e.g. 2026-12-16T01:40:00.123456Z) to epoch seconds.
parse_iso_epoch() {
    _iso="$(printf '%s' "${1:-}" | cut -d'.' -f1 | tr -d 'Z')"
    [ -n "$_iso" ] || { printf '0\n'; return 0; }
    # BusyBox/GNU date supports -u -d; BSD/macOS date uses -ju -f.
    date -u -d "${_iso}Z" +%s 2>/dev/null \
        || date -ju -f "%Y-%m-%dT%H:%M:%S" "$_iso" +%s 2>/dev/null \
        || printf '0\n'
}

sleep_interruptible() {
    _secs="$1"
    [ "$_secs" -gt 0 ] 2>/dev/null || return 0
    [ "$STOP_REQUESTED" -eq 0 ] || return 1
    sleep "$_secs" &
    SLEEP_PID=$!
    wait "$SLEEP_PID" 2>/dev/null || true
    SLEEP_PID=""
    [ "$STOP_REQUESTED" -eq 0 ]
}

handle_signal() {
    STOP_REQUESTED=1
    if [ -n "$SLEEP_PID" ]; then
        kill "$SLEEP_PID" 2>/dev/null || true
    fi
}

load_env_file() {
    if [ -n "${ENV_FILE:-}" ] && [ -f "$ENV_FILE" ]; then
        set -a
        # shellcheck disable=SC1090
        . "$ENV_FILE"
        set +a
        log "[Config] Loaded environment from $ENV_FILE"
    fi
}
