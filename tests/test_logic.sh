#!/bin/sh
set -eu

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# Syntax check all scripts
sh -n "$REPO_ROOT/entrypoint.sh"
for f in "$REPO_ROOT"/lib/*.sh; do
    sh -n "$f"
done

# Stub docker & curl in PATH
MOCK_BIN="$TMP_DIR/bin"
mkdir -p "$MOCK_BIN"
export PATH="$MOCK_BIN:$PATH"

cat > "$MOCK_BIN/docker" <<'EOF'
#!/bin/sh
if [ "$1" = "inspect" ]; then
    if [ "$3" = "{{.State.StartedAt}}" ]; then
        cat "${MOCK_DOCKER_STARTED_AT_FILE}" 2>/dev/null || true
    elif [ "$3" = "{{.State.Running}}" ]; then
        printf 'true\n'
    fi
    exit 0
fi
if [ "$1" = "exec" ]; then
    printf '%s\n' "$*" >> "${MOCK_RCON_LOG}"
    if [ "${3:-}" = "rcon-cli" ] && [ "${4:-}" = "list" ]; then
        printf 'There are 0 of a max of 20 players online:\n'
    fi
    exit 0
fi
if [ "$1" = "restart" ]; then
    printf 'restart %s\n' "$2" >> "${MOCK_RCON_LOG}"
    exit 0
fi
exit 0
EOF
chmod +x "$MOCK_BIN/docker"

cat > "$MOCK_BIN/curl" <<'EOF'
#!/bin/sh
# Minimal curl mock supporting -D <hdr> -o <out> -w '%{http_code}' and stdout JSON
HDR_FILE=""
OUT_FILE=""
WRITE_FMT=""
URL=""
HAS_IF_NONE_MATCH=0
while [ "$#" -gt 0 ]; do
    case "$1" in
        -D) HDR_FILE="$2"; shift 2 ;;
        -o) OUT_FILE="$2"; shift 2 ;;
        -w) WRITE_FMT="$2"; shift 2 ;;
        -H)
            case "$2" in
                If-None-Match:*) HAS_IF_NONE_MATCH=1 ;;
            esac
            shift 2 ;;
        -s|-S|-sS|-sSL|-L) shift ;;
        --max-time) shift 2 ;;
        *) URL="$1"; shift ;;
    esac
done

CODE="200"
BODY=""
HDR=""

case "$URL" in
    *"/api/whitelist.json")
        if [ "$HAS_IF_NONE_MATCH" -eq 1 ]; then
            CODE="304"
        else
            HDR="HTTP/1.1 200 OK\r\nETag: \"wl-v1\"\r\n"
            BODY='[{"uuid":"00000000-0000-0000-0000-000000000001","name":"Steve"}]'
        fi
        ;;
    *"/repos/College-Debt/resource-pack/releases/latest")
        BODY='{"tag_name":"v2026.12.16-1","assets":[{"id":123,"name":"datapack.zip","updated_at":"2026-12-16T01:00:00Z","digest":"sha256:abc"},{"id":124,"name":"resource-pack.zip","updated_at":"2026-12-16T01:00:00Z"}]}'
        ;;
    *"/v2/project/vanilla-plus-data-pack")
        BODY='{"id":"9eokjKUM"}'
        ;;
    *"/v2/project/9eokjKUM/version"*)
        BODY='[{"version_number":"28.0","files":[{"filename":"Vanilla+ 28.0 Data Pack.zip","url":"https://cdn.modrinth.com/data/9eokjKUM/versions/newver/Vanilla%2B%2028.0%20Data%20Pack.zip","primary":true},{"filename":"Vanilla+ 28.0 Resource Pack.zip","url":"https://cdn.modrinth.com/data/9eokjKUM/versions/newver/Vanilla%2B%2028.0%20Resource%20Pack.zip","primary":false}]}]'
        ;;
esac

if [ -n "$HDR_FILE" ]; then
    printf '%b' "$HDR" > "$HDR_FILE"
fi
if [ -n "$OUT_FILE" ]; then
    printf '%s' "$BODY" > "$OUT_FILE"
elif [ -n "$BODY" ]; then
    printf '%s' "$BODY"
fi
if [ -n "$WRITE_FMT" ]; then
    printf '%s' "$CODE"
fi
EOF
chmod +x "$MOCK_BIN/curl"

export MC_CONTAINER_NAME="cdsmp"
export MC_DATA_DIR="$TMP_DIR/data"
mkdir -p "$MC_DATA_DIR/config"
export MOCK_DOCKER_STARTED_AT_FILE="$TMP_DIR/started_at"
export MOCK_RCON_LOG="$TMP_DIR/rcon.log"
: > "$MOCK_RCON_LOG"

. "$REPO_ROOT/lib/common.sh"
. "$REPO_ROOT/lib/docker.sh"
. "$REPO_ROOT/lib/whitelist.sh"
. "$REPO_ROOT/lib/datapack.sh"
. "$REPO_ROOT/lib/modrinth_packs.sh"
. "$REPO_ROOT/lib/scheduler.sh"

# 1. Boolean helper
is_true "true"
is_true "YES"
is_true "1"
if is_true "false"; then echo "FAIL: false"; exit 1; fi

# 2. ISO epoch parser
EP="$(parse_iso_epoch "2026-12-16T01:40:00.123456Z")"
[ "$EP" -gt 1700000000 ]

# 3. Whitelist sync + 304 ETag caching
export ENABLE_WHITELIST_SYNC="true"
export WHITELIST_SYNC_URL="https://collegedebt.app/api/whitelist.json"
export WHITELIST_SYNC_TOKEN="secret"
export WHITELIST_FILE="$MC_DATA_DIR/whitelist.json"
export WHITELIST_ETAG_FILE="$TMP_DIR/whitelist.etag"
sync_whitelist
grep -q '"Steve"' "$WHITELIST_FILE"
[ "$(cat "$WHITELIST_ETAG_FILE")" = '"wl-v1"' ]
grep -q 'rcon-cli whitelist reload' "$MOCK_RCON_LOG"

# Second sync hits 304 and does not reload again
: > "$MOCK_RCON_LOG"
sync_whitelist
[ ! -s "$MOCK_RCON_LOG" ]

# 4. Datapack watcher (tracks specific asset)
export ENABLE_DATAPACK_WATCH="true"
export DATAPACK_REPO="College-Debt/resource-pack"
export DATAPACK_ASSET_NAME="datapack.zip"
DP_STATE="$(fetch_datapack_state)"
[ "$DP_STATE" = "v2026.12.16-1|123|2026-12-16T01:00:00Z|sha256:abc" ]

# 5. Modrinth pack URL sync (auto-detect MC version + filename regex + preserve order)
cat > "$MC_DATA_DIR/.fabric-manifest.json" <<'EOF'
{"origin":{"game":"26.3"}}
EOF
[ "$(detect_mc_version)" = "26.3" ]

export RESOURCE_PACK_CONFIG_FILE="$MC_DATA_DIR/config/server-resource-pack-manager.json"
cat > "$RESOURCE_PACK_CONFIG_FILE" <<'EOF'
{
  "autoSend": true,
  "promptMessage": "",
  "required": true,
  "resourcePacks": [
    "https://cdn.modrinth.com/data/9eokjKUM/versions/58YGAtyK/Vanilla%2B%2027.0%20Resource%20Pack.zip",
    "https://github.com/College-Debt-SMP/resource-pack/releases/latest/download/resource-pack.zip"
  ]
}
EOF
export ENABLE_MODRINTH_PACK_SYNC="true"
export MODRINTH_PACK_TARGETS='vanilla-plus-data-pack|datapack|true|Resource Pack\.zip$'
sync_modrinth_packs
jq -e '.resourcePacks[0] == "https://cdn.modrinth.com/data/9eokjKUM/versions/newver/Vanilla%2B%2028.0%20Resource%20Pack.zip"' "$RESOURCE_PACK_CONFIG_FILE" >/dev/null
jq -e '.resourcePacks[1] == "https://github.com/College-Debt-SMP/resource-pack/releases/latest/download/resource-pack.zip"' "$RESOURCE_PACK_CONFIG_FILE" >/dev/null

# Second Modrinth sync returns 2 (unchanged)
RC=0
sync_modrinth_packs || RC=$?
[ "$RC" -eq 2 ]

# 6. Routine scheduler cooldown check
export ENABLE_ROUTINE_RESTART="true"
RESTART_TIME="$(date +'%H:%M')"
export RESTART_TIME
export RESTART_COOLDOWN_SECONDS="21600"
export LAST_SCHEDULED_DATE=""
date -u +'%Y-%m-%dT%H:%M:%SZ' > "$MOCK_DOCKER_STARTED_AT_FILE"
if check_routine_restart_window; then
    echo "FAIL: should have skipped due to cooldown"
    exit 1
fi

# Expired cooldown (started 10h ago)
export LAST_SCHEDULED_DATE=""
OLD_EPOCH=$(($(date -u +%s) - 36000))
date -u -d "@$OLD_EPOCH" +'%Y-%m-%dT%H:%M:%SZ' 2>/dev/null > "$MOCK_DOCKER_STARTED_AT_FILE" \
    || date -u -r "$OLD_EPOCH" +'%Y-%m-%dT%H:%M:%SZ' > "$MOCK_DOCKER_STARTED_AT_FILE"
check_routine_restart_window

echo "ALL TESTS PASSED"
