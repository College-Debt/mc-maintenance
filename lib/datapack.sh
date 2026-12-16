# shellcheck shell=sh

fetch_datapack_state() {
    is_true "$ENABLE_DATAPACK_WATCH" || return 0
    [ -n "${DATAPACK_REPO:-}" ] || return 0

    _dp_url="https://api.github.com/repos/${DATAPACK_REPO}/releases/latest"
    _dp_body="/tmp/datapack_release.json"

    if [ -n "${GITHUB_TOKEN:-}" ]; then
        _dp_code="$(curl -sSL --max-time 15 -o "$_dp_body" -w '%{http_code}' \
            -H "Accept: application/vnd.github+json" \
            -H "Authorization: Bearer ${GITHUB_TOKEN}" \
            -H "User-Agent: mc-maintenance" \
            "$_dp_url" 2>/dev/null || printf '000')"
    else
        _dp_code="$(curl -sSL --max-time 15 -o "$_dp_body" -w '%{http_code}' \
            -H "Accept: application/vnd.github+json" \
            -H "User-Agent: mc-maintenance" \
            "$_dp_url" 2>/dev/null || printf '000')"
    fi

    if [ "$_dp_code" != "200" ] || [ ! -s "$_dp_body" ]; then
        rm -f "$_dp_body"
        return 1
    fi

    if [ -n "${DATAPACK_ASSET_NAME:-}" ]; then
        _dp_state="$(jq -r --arg name "$DATAPACK_ASSET_NAME" '
            (.assets // [] | map(select(.name == $name)) | first) as $a |
            if $a then "\(.tag_name // "")|\($a.id)|\($a.updated_at // "")|\($a.digest // "")" else empty end
        ' "$_dp_body" 2>/dev/null || true)"
    else
        _dp_state="$(jq -r '.tag_name // empty' "$_dp_body" 2>/dev/null || true)"
    fi

    rm -f "$_dp_body"
    [ -n "$_dp_state" ] || return 1
    printf '%s' "$_dp_state"
}
