# shellcheck shell=sh

get_container_start() {
    docker inspect -f '{{.State.StartedAt}}' "$MC_CONTAINER_NAME" 2>/dev/null || true
}

get_container_start_epoch() {
    _start_str="$(get_container_start)"
    parse_iso_epoch "$_start_str"
}

is_container_running() {
    _running="$(docker inspect -f '{{.State.Running}}' "$MC_CONTAINER_NAME" 2>/dev/null || true)"
    [ "$_running" = "true" ]
}

rcon_exec() {
    docker exec "$MC_CONTAINER_NAME" rcon-cli "$@"
}

rcon_tellraw() {
    _msg_json="$(jq -nc --arg t "$1" '{text: $t}')"
    rcon_exec tellraw @a "$_msg_json" >/dev/null 2>&1 || true
}

get_online_player_count() {
    _list_out="$(rcon_exec list 2>/dev/null || true)"
    # Matches "There are 0 of a max of 20 players online:"
    printf '%s' "$_list_out" | sed -n 's/^There are \([0-9][0-9]*\) .*/\1/p' | head -n 1
}

# Sleeps for duration in 5s increments; cancels if container restarts externally.
sleep_with_cancel() {
    _swc_duration="$1"
    _swc_initial_start="$2"
    _swc_elapsed=0
    _swc_wl_elapsed=0

    while [ "$_swc_elapsed" -lt "$_swc_duration" ]; do
        sleep_interruptible 5 || return 1
        _swc_elapsed=$((_swc_elapsed + 5))
        _swc_wl_elapsed=$((_swc_wl_elapsed + 5))

        _swc_current_start="$(get_container_start)"
        if [ -n "$_swc_initial_start" ] && [ -n "$_swc_current_start" ] && [ "$_swc_current_start" != "$_swc_initial_start" ]; then
            rcon_tellraw "[System] Manual restart detected! Scheduled countdown cancelled."
            log "[Restarter] Manual restart detected during countdown; cancelling."
            return 1
        fi

        # Keep whitelist fresh during long 10-minute countdowns.
        if is_true "$ENABLE_WHITELIST_SYNC" && [ "$_swc_wl_elapsed" -ge "$WHITELIST_SYNC_INTERVAL_SECONDS" ]; then
            _swc_wl_elapsed=0
            sync_whitelist || true
        fi
    done
    return 0
}

perform_restart() {
    _pr_initial_start="$(get_container_start)"

    if is_true "$RESTART_SKIP_COUNTDOWN_IF_EMPTY"; then
        _pr_online="$(get_online_player_count)"
        if [ "$_pr_online" = "0" ]; then
            log "[Restarter] 0 players online; restarting $MC_CONTAINER_NAME immediately."
            docker restart "$MC_CONTAINER_NAME" >/dev/null
            if is_true "$ENABLE_WHITELIST_SYNC"; then
                sync_whitelist || true
            fi
            return 0
        fi
    fi

    log "[Restarter] Starting 10-minute restart countdown for $MC_CONTAINER_NAME."
    rcon_tellraw "[System] Server will restart in 10 minutes"
    sleep_with_cancel 300 "$_pr_initial_start" || return 1
    rcon_tellraw "[System] Server will restart in 5 minutes"
    sleep_with_cancel 240 "$_pr_initial_start" || return 1
    rcon_tellraw "[System] Server will restart in 1 minutes"
    sleep_with_cancel 50 "$_pr_initial_start" || return 1
    rcon_tellraw "[System] Server restarting in 10"
    sleep_with_cancel 10 "$_pr_initial_start" || return 1

    rcon_exec kick @a "$RESTART_KICK_MESSAGE" >/dev/null 2>&1 || true
    log "[Restarter] Restarting $MC_CONTAINER_NAME..."
    docker restart "$MC_CONTAINER_NAME" >/dev/null

    if is_true "$ENABLE_WHITELIST_SYNC"; then
        sync_whitelist || true
    fi
    return 0
}
