# shellcheck shell=sh

WHITELIST_ETAG_FILE="${WHITELIST_ETAG_FILE:-/tmp/whitelist.etag}"

sync_whitelist() {
    is_true "$ENABLE_WHITELIST_SYNC" || return 0
    if [ -z "${WHITELIST_SYNC_URL:-}" ] || [ -z "${WHITELIST_SYNC_TOKEN:-}" ]; then
        if [ "${WHITELIST_WARNED_MISSING:-0}" -eq 0 ]; then
            log "[Whitelist] Enabled but WHITELIST_SYNC_URL or WHITELIST_SYNC_TOKEN is unset; skipping."
            WHITELIST_WARNED_MISSING=1
        fi
        return 0
    fi

    _wl_tmp="${WHITELIST_FILE}.tmp"
    _wl_hdr="/tmp/whitelist.hdr"
    _wl_etag=""
    if [ -f "$WHITELIST_ETAG_FILE" ] && [ -f "$WHITELIST_FILE" ]; then
        _wl_etag="$(cat "$WHITELIST_ETAG_FILE" 2>/dev/null || true)"
    fi

    if [ -n "$_wl_etag" ]; then
        _wl_code="$(curl -sS --max-time 15 -D "$_wl_hdr" -o "$_wl_tmp" -w '%{http_code}' \
            -H "Authorization: Bearer ${WHITELIST_SYNC_TOKEN}" \
            -H "If-None-Match: ${_wl_etag}" \
            "$WHITELIST_SYNC_URL" 2>/dev/null || printf '000')"
    else
        _wl_code="$(curl -sS --max-time 15 -D "$_wl_hdr" -o "$_wl_tmp" -w '%{http_code}' \
            -H "Authorization: Bearer ${WHITELIST_SYNC_TOKEN}" \
            "$WHITELIST_SYNC_URL" 2>/dev/null || printf '000')"
    fi

    if [ "$_wl_code" = "304" ]; then
        rm -f "$_wl_tmp"
        return 0
    fi

    if [ "$_wl_code" = "200" ] && [ -s "$_wl_tmp" ] \
        && jq -e 'type == "array" and (length == 0 or (.[0] | has("uuid")))' "$_wl_tmp" >/dev/null 2>&1; then
        _wl_new_etag="$(grep -i '^etag:' "$_wl_hdr" | tail -n 1 | cut -d':' -f2- | tr -d ' \r\n' || true)"
        if [ -n "$_wl_new_etag" ]; then
            printf '%s' "$_wl_new_etag" > "$WHITELIST_ETAG_FILE"
        fi

        _wl_new_hash="$(file_sha256 "$_wl_tmp")"
        _wl_cur_hash=""
        if [ -f "$WHITELIST_FILE" ]; then
            _wl_cur_hash="$(file_sha256 "$WHITELIST_FILE")"
        fi

        if [ "$_wl_new_hash" != "$_wl_cur_hash" ]; then
            chmod 644 "$_wl_tmp" 2>/dev/null || true
            mv -f "$_wl_tmp" "$WHITELIST_FILE"
            if rcon_exec whitelist reload >/dev/null 2>&1; then
                log "[Whitelist] Reloaded whitelist.json (sha256: $_wl_new_hash)"
            else
                log "[Whitelist] Updated whitelist.json on disk (RCON not ready yet)"
            fi
        else
            rm -f "$_wl_tmp"
        fi
    else
        rm -f "$_wl_tmp"
        log "[Whitelist] Sync warning (http=$_wl_code)"
    fi
}
