# shellcheck shell=sh

detect_mc_version() {
    if [ -n "${MC_VERSION:-}" ]; then
        printf '%s' "$MC_VERSION"
        return 0
    fi
    _dm_manifest="${MC_DATA_DIR}/.fabric-manifest.json"
    if [ -f "$_dm_manifest" ]; then
        jq -r '.origin.game // empty' "$_dm_manifest" 2>/dev/null || true
    fi
}

# Resolve latest Modrinth file URL & project_id for a target spec:
#   <slug_or_id>|<loader>|<match_mc_version>|<file_regex>
resolve_modrinth_target() {
    _rm_slug="$1"
    _rm_loader="${2:-datapack}"
    _rm_match_mc="${3:-true}"
    _rm_regex="${4:-}"
    _rm_mc_ver="${5:-}"

    _rm_proj_json="$(curl -sS --max-time 15 -H "User-Agent: mc-maintenance" \
        "https://api.modrinth.com/v2/project/${_rm_slug}" 2>/dev/null || true)"
    _rm_proj_id="$(printf '%s' "$_rm_proj_json" | jq -r '.id // empty' 2>/dev/null || true)"
    [ -n "$_rm_proj_id" ] || return 1

    _rm_loaders_param="$(jq -rn --arg l "$_rm_loader" '[$l] | tojson | @uri')"
    _rm_url="https://api.modrinth.com/v2/project/${_rm_proj_id}/version?loaders=${_rm_loaders_param}"
    if is_true "$_rm_match_mc" && [ -n "$_rm_mc_ver" ]; then
        _rm_gv_param="$(jq -rn --arg g "$_rm_mc_ver" '[$g] | tojson | @uri')"
        _rm_url="${_rm_url}&game_versions=${_rm_gv_param}"
    fi

    _rm_vers_json="$(curl -sS --max-time 15 -H "User-Agent: mc-maintenance" "$_rm_url" 2>/dev/null || true)"
    [ -n "$_rm_vers_json" ] || return 1

    _rm_file_url="$(printf '%s' "$_rm_vers_json" | jq -r --arg re "$_rm_regex" '
        [
            .[] | .files[] |
            select(if $re != "" then (.filename | test($re)) else (.primary == true or true) end) |
            .url
        ] | first // empty
    ' 2>/dev/null || true)"
    [ -n "$_rm_file_url" ] || return 1

    printf '%s|%s' "$_rm_proj_id" "$_rm_file_url"
}

# Updates matching Modrinth URLs inside server-resource-pack-manager.json.
# Returns: 0 if updated, 2 if unchanged, 1 on error/unavailable.
sync_modrinth_packs() {
    is_true "$ENABLE_MODRINTH_PACK_SYNC" || return 2
    [ -n "${MODRINTH_PACK_TARGETS:-}" ] || return 2
    if [ ! -f "$RESOURCE_PACK_CONFIG_FILE" ]; then
        log "[ModrinthSync] Config file not found at $RESOURCE_PACK_CONFIG_FILE; skipping."
        return 1
    fi

    _mp_mc_ver="$(detect_mc_version)"
    _mp_tmp="/tmp/srpm.json.tmp"
    cp "$RESOURCE_PACK_CONFIG_FILE" "$_mp_tmp" || return 1

    _mp_old_ifs="$IFS"
    IFS=','
    for _mp_entry in $MODRINTH_PACK_TARGETS; do
        IFS="$_mp_old_ifs"
        # Trim surrounding spaces
        _mp_entry="$(printf '%s' "$_mp_entry" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
        [ -n "$_mp_entry" ] || { IFS=','; continue; }

        _mp_slug="$(printf '%s' "$_mp_entry" | cut -d'|' -f1)"
        _mp_loader="$(printf '%s' "$_mp_entry" | cut -d'|' -f2)"
        _mp_match_mc="$(printf '%s' "$_mp_entry" | cut -d'|' -f3)"
        _mp_regex="$(printf '%s' "$_mp_entry" | cut -d'|' -f4-)"

        _mp_res="$(resolve_modrinth_target "$_mp_slug" "$_mp_loader" "$_mp_match_mc" "$_mp_regex" "$_mp_mc_ver" || true)"
        if [ -z "$_mp_res" ]; then
            log "[ModrinthSync] Warning: failed to resolve target '$_mp_slug' (mc=${_mp_mc_ver:-any})"
            IFS=','
            continue
        fi

        _mp_pid="$(printf '%s' "$_mp_res" | cut -d'|' -f1)"
        _mp_new_url="$(printf '%s' "$_mp_res" | cut -d'|' -f2-)"
        _mp_prefix="https://cdn.modrinth.com/data/${_mp_pid}/"

        _mp_next="/tmp/srpm.json.next"
        if jq --arg prefix "$_mp_prefix" --arg url "$_mp_new_url" '
            .resourcePacks |= map(if startswith($prefix) then $url else . end)
        ' "$_mp_tmp" > "$_mp_next" && jq empty "$_mp_next" >/dev/null 2>&1; then
            mv -f "$_mp_next" "$_mp_tmp"
        else
            rm -f "$_mp_next"
        fi
        IFS=','
    done
    IFS="$_mp_old_ifs"

    _mp_old_hash="$(file_sha256 "$RESOURCE_PACK_CONFIG_FILE")"
    _mp_new_hash="$(file_sha256 "$_mp_tmp")"
    if [ "$_mp_old_hash" != "$_mp_new_hash" ]; then
        # Write in-place so single-file Docker bind mounts do not fail with EBUSY.
        cat "$_mp_tmp" > "$RESOURCE_PACK_CONFIG_FILE"
        rm -f "$_mp_tmp"
        log "[ModrinthSync] Updated $RESOURCE_PACK_CONFIG_FILE (mc=${_mp_mc_ver:-any}, sha256=$_mp_new_hash)"
        return 0
    fi

    rm -f "$_mp_tmp"
    return 2
}
