# shellcheck shell=sh

hhmm_to_minutes() {
    _hm_val="$1"
    _hm_h="$(printf '%s' "$_hm_val" | cut -d':' -f1 | sed 's/^0*//')"
    _hm_m="$(printf '%s' "$_hm_val" | cut -d':' -f2 | sed 's/^0*//')"
    [ -n "$_hm_h" ] || _hm_h=0
    [ -n "$_hm_m" ] || _hm_m=0
    printf '%d' $((_hm_h * 60 + _hm_m))
}

# Evaluates whether a routine restart should trigger right now.
# Uses a 10-minute grace window (>= target && < target + 10) so polling drift never skips a day.
check_routine_restart_window() {
    is_true "$ENABLE_ROUTINE_RESTART" || return 1

    _sr_today="$(date +'%Y-%m-%d')"
    [ "${LAST_SCHEDULED_DATE:-}" != "$_sr_today" ] || return 1

    _sr_now_hhmm="$(date +'%H:%M')"
    _sr_now_min="$(hhmm_to_minutes "$_sr_now_hhmm")"
    _sr_target_min="$(hhmm_to_minutes "$RESTART_TIME")"

    if [ "$_sr_now_min" -lt "$_sr_target_min" ] || [ "$_sr_now_min" -ge $((_sr_target_min + 10)) ]; then
        return 1
    fi

    LAST_SCHEDULED_DATE="$_sr_today"

    _sr_last_start_epoch="$(get_container_start_epoch)"
    _sr_now_epoch="$(date -u +%s)"
    _sr_since=$((_sr_now_epoch - _sr_last_start_epoch))

    if [ "$_sr_last_start_epoch" -gt 0 ] && [ "$_sr_since" -lt "$RESTART_COOLDOWN_SECONDS" ]; then
        _sr_h=$((_sr_since / 3600))
        _sr_m=$(((_sr_since % 3600) / 60))
        log "[Scheduler] Skipping $RESTART_TIME restart (server started ${_sr_h}h ${_sr_m}m ago, within ${RESTART_COOLDOWN_SECONDS}s cooldown)"
        return 1
    fi

    return 0
}
