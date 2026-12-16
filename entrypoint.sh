#!/bin/sh
set -eu

LIB_DIR="${MC_MAINT_LIB_DIR:-/usr/local/lib/mc-maintenance}"
# shellcheck source=lib/common.sh
. "${LIB_DIR}/common.sh"

# Load optional secret env file before resolving defaults.
ENV_FILE="${ENV_FILE:-/run/secrets/whitelist.env}"
load_env_file

MC_CONTAINER_NAME="${MC_CONTAINER_NAME:-cdsmp}"
MC_DATA_DIR="${MC_DATA_DIR:-/data}"
POLL_INTERVAL_SECONDS="${POLL_INTERVAL_SECONDS:-60}"

ENABLE_WHITELIST_SYNC="${ENABLE_WHITELIST_SYNC:-true}"
WHITELIST_SYNC_INTERVAL_SECONDS="${WHITELIST_SYNC_INTERVAL_SECONDS:-60}"
WHITELIST_FILE="${WHITELIST_FILE:-${MC_DATA_DIR}/whitelist.json}"

ENABLE_DATAPACK_WATCH="${ENABLE_DATAPACK_WATCH:-true}"
DATAPACK_REPO="${DATAPACK_REPO:-College-Debt/resource-pack}"
DATAPACK_ASSET_NAME="${DATAPACK_ASSET_NAME:-datapack.zip}"
DATAPACK_CHECK_INTERVAL_SECONDS="${DATAPACK_CHECK_INTERVAL_SECONDS:-300}"
DATAPACK_UPDATE_MESSAGE="${DATAPACK_UPDATE_MESSAGE:-[System] New Datapack update detected!}"

ENABLE_ROUTINE_RESTART="${ENABLE_ROUTINE_RESTART:-true}"
RESTART_TIME="${RESTART_TIME:-11:00}"
RESTART_COOLDOWN_SECONDS="${RESTART_COOLDOWN_SECONDS:-21600}"
RESTART_KICK_MESSAGE="${RESTART_KICK_MESSAGE:-Performing routine maintenance restart. You can rejoin in a little bit}"
RESTART_SKIP_COUNTDOWN_IF_EMPTY="${RESTART_SKIP_COUNTDOWN_IF_EMPTY:-false}"

ENABLE_MODRINTH_PACK_SYNC="${ENABLE_MODRINTH_PACK_SYNC:-false}"
RESOURCE_PACK_CONFIG_FILE="${RESOURCE_PACK_CONFIG_FILE:-${MC_DATA_DIR}/config/server-resource-pack-manager.json}"
MODRINTH_PACK_TARGETS="${MODRINTH_PACK_TARGETS:-}"
MODRINTH_PACK_SYNC_MODE="${MODRINTH_PACK_SYNC_MODE:-on_start}"
MODRINTH_PACK_SYNC_INTERVAL_SECONDS="${MODRINTH_PACK_SYNC_INTERVAL_SECONDS:-3600}"
MC_VERSION="${MC_VERSION:-}"

# shellcheck source=lib/docker.sh
. "${LIB_DIR}/docker.sh"
# shellcheck source=lib/whitelist.sh
. "${LIB_DIR}/whitelist.sh"
# shellcheck source=lib/datapack.sh
. "${LIB_DIR}/datapack.sh"
# shellcheck source=lib/modrinth_packs.sh
. "${LIB_DIR}/modrinth_packs.sh"
# shellcheck source=lib/scheduler.sh
. "${LIB_DIR}/scheduler.sh"

trap handle_signal TERM INT

log "[Init] mc-maintenance starting (target=$MC_CONTAINER_NAME tz=${TZ:-UTC} whitelist=$ENABLE_WHITELIST_SYNC datapack=$ENABLE_DATAPACK_WATCH routine=$ENABLE_ROUTINE_RESTART@$RESTART_TIME modrinth_sync=$ENABLE_MODRINTH_PACK_SYNC:$MODRINTH_PACK_SYNC_MODE)"

if is_true "$ENABLE_WHITELIST_SYNC"; then
    sync_whitelist || true
fi

CURRENT_DATAPACK_STATE=""
if is_true "$ENABLE_DATAPACK_WATCH"; then
    CURRENT_DATAPACK_STATE="$(fetch_datapack_state || true)"
    if [ -n "$CURRENT_DATAPACK_STATE" ]; then
        log "[Datapack] Initial baseline for $DATAPACK_REPO (${DATAPACK_ASSET_NAME:-tag}): $CURRENT_DATAPACK_STATE"
    else
        log "[Datapack] Warning: could not fetch initial baseline for $DATAPACK_REPO; will retry."
    fi
fi

LAST_SCHEDULED_DATE=""
LAST_SEEN_START=""
PENDING_MODRINTH_SYNC=0
PENDING_MODRINTH_RELOAD=0

if is_true "$ENABLE_MODRINTH_PACK_SYNC"; then
    PENDING_MODRINTH_SYNC=1
    LAST_SEEN_START="$(get_container_start)"
fi

ELAPSED_WHITELIST=0
ELAPSED_DATAPACK=0
ELAPSED_MODRINTH=0

while [ "$STOP_REQUESTED" -eq 0 ]; do
    if is_true "$ENABLE_WHITELIST_SYNC" && [ "$ELAPSED_WHITELIST" -ge "$WHITELIST_SYNC_INTERVAL_SECONDS" ]; then
        ELAPSED_WHITELIST=0
        sync_whitelist || true
    fi

    if is_true "$ENABLE_MODRINTH_PACK_SYNC"; then
        _cur_start="$(get_container_start)"
        if [ -n "$_cur_start" ] && [ "$_cur_start" != "$LAST_SEEN_START" ]; then
            LAST_SEEN_START="$_cur_start"
            if [ "$MODRINTH_PACK_SYNC_MODE" = "on_start" ] || [ "$MODRINTH_PACK_SYNC_MODE" = "both" ]; then
                PENDING_MODRINTH_SYNC=1
            fi
        fi

        if [ "$MODRINTH_PACK_SYNC_MODE" = "periodic" ] || [ "$MODRINTH_PACK_SYNC_MODE" = "both" ]; then
            if [ "$ELAPSED_MODRINTH" -ge "$MODRINTH_PACK_SYNC_INTERVAL_SECONDS" ]; then
                ELAPSED_MODRINTH=0
                PENDING_MODRINTH_SYNC=1
            fi
        fi

        if [ "$PENDING_MODRINTH_SYNC" -eq 1 ] && is_container_running; then
            PENDING_MODRINTH_SYNC=0
            _sync_rc=0
            sync_modrinth_packs || _sync_rc=$?
            if [ "$_sync_rc" -eq 0 ]; then
                PENDING_MODRINTH_RELOAD=1
            fi
        fi

        if [ "$PENDING_MODRINTH_RELOAD" -eq 1 ] && is_container_running; then
            if rcon_exec resourcePackManager reload >/dev/null 2>&1; then
                PENDING_MODRINTH_RELOAD=0
                log "[ModrinthSync] Reloaded Server ResourcePack Manager via RCON"
            fi
        fi
    fi

    if check_routine_restart_window; then
        perform_restart || true
        if is_true "$ENABLE_DATAPACK_WATCH"; then
            _new_dp_state="$(fetch_datapack_state || true)"
            [ -n "$_new_dp_state" ] && CURRENT_DATAPACK_STATE="$_new_dp_state"
        fi
    fi

    if is_true "$ENABLE_DATAPACK_WATCH" && [ "$ELAPSED_DATAPACK" -ge "$DATAPACK_CHECK_INTERVAL_SECONDS" ]; then
        ELAPSED_DATAPACK=0
        _latest_dp_state="$(fetch_datapack_state || true)"
        if [ -n "$_latest_dp_state" ]; then
            if [ -z "$CURRENT_DATAPACK_STATE" ]; then
                CURRENT_DATAPACK_STATE="$_latest_dp_state"
                log "[Datapack] Baseline initialized: $CURRENT_DATAPACK_STATE"
            elif [ "$_latest_dp_state" != "$CURRENT_DATAPACK_STATE" ]; then
                log "[Datapack] Change detected ($CURRENT_DATAPACK_STATE -> $_latest_dp_state)"
                rcon_tellraw "$DATAPACK_UPDATE_MESSAGE"
                if perform_restart; then
                    _post_dp_state="$(fetch_datapack_state || true)"
                    CURRENT_DATAPACK_STATE="${_post_dp_state:-$_latest_dp_state}"
                fi
            fi
        fi
    fi

    sleep_interruptible "$POLL_INTERVAL_SECONDS" || break
    ELAPSED_WHITELIST=$((ELAPSED_WHITELIST + POLL_INTERVAL_SECONDS))
    ELAPSED_DATAPACK=$((ELAPSED_DATAPACK + POLL_INTERVAL_SECONDS))
    ELAPSED_MODRINTH=$((ELAPSED_MODRINTH + POLL_INTERVAL_SECONDS))
done

log "[Init] Shutdown requested; exiting cleanly."
