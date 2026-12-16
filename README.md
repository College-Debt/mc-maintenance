# mc-maintenance

Lightweight sidecar helper image (`ghcr.io/college-debt/mc-maintenance`) for College Debt SMP Minecraft servers running [`itzg/minecraft-server`](https://github.com/itzg/docker-minecraft-server).

## Features (all toggleable via environment)

1. **Whitelist Sync (`ENABLE_WHITELIST_SYNC`)** — Polls a Cloudflare Worker JSON endpoint with Bearer auth and `ETag` (`If-None-Match`), validates entries, writes `/data/whitelist.json` atomically, and triggers `rcon-cli whitelist reload`.
2. **Datapack Release Watcher (`ENABLE_DATAPACK_WATCH`)** — Polls a GitHub repository's latest release (optionally filtered to a specific asset such as `datapack.zip`) and initiates a graceful countdown + restart when updated.
3. **Routine Scheduled Restart (`ENABLE_ROUTINE_RESTART`)** — Triggers a daily graceful restart at `RESTART_TIME` in `TZ` (default `11:00` in `America/Los_Angeles`), skipping if the server was already restarted within `RESTART_COOLDOWN_SECONDS` (default 6h) and cancelling automatically if a manual restart happens mid-countdown.
4. **Modrinth Resource Pack URL Sync (`ENABLE_MODRINTH_PACK_SYNC`)** — Reads the active Minecraft version from `/data/.fabric-manifest.json`, resolves updated Modrinth CDN URLs for configured targets, updates `server-resource-pack-manager.json` in-place (bind-mount safe), and triggers `rcon-cli resourcePackManager reload` on server start/restart.

## Environment Variables

| Variable | Default | Description |
| :--- | :--- | :--- |
| `TZ` | `UTC` | Container timezone (e.g. `America/Los_Angeles`) |
| `MC_CONTAINER_NAME` | `cdsmp` | Target Minecraft container name |
| `MC_DATA_DIR` | `/data` | Server `/data` volume mount path |
| `POLL_INTERVAL_SECONDS` | `60` | Main loop interval |
| `ENV_FILE` | `/run/secrets/whitelist.env` | Optional mounted secret file sourced on startup |
| `ENABLE_WHITELIST_SYNC` | `true` | Enable/disable whitelist syncing |
| `WHITELIST_SYNC_URL` | `""` | Whitelist JSON URL |
| `WHITELIST_SYNC_TOKEN` | `""` | Bearer token for whitelist endpoint |
| `WHITELIST_SYNC_INTERVAL_SECONDS` | `60` | Minimum interval between whitelist syncs |
| `ENABLE_DATAPACK_WATCH` | `true` | Enable/disable datapack release watcher |
| `DATAPACK_REPO` | `College-Debt/resource-pack` | GitHub `owner/repo` |
| `DATAPACK_ASSET_NAME` | `datapack.zip` | Release asset name to track (empty = track `tag_name`) |
| `GITHUB_TOKEN` | `""` | Optional GitHub token for higher API rate limits |
| `DATAPACK_CHECK_INTERVAL_SECONDS` | `300` | GitHub release check cadence |
| `DATAPACK_UPDATE_MESSAGE` | `[System] New Datapack update detected!` | RCON banner sent before countdown |
| `ENABLE_ROUTINE_RESTART` | `true` | Enable/disable daily scheduled restart |
| `RESTART_TIME` | `11:00` | 24h `HH:MM` restart time in `TZ` |
| `RESTART_COOLDOWN_SECONDS` | `21600` | Cooldown window in seconds (6h) |
| `RESTART_KICK_MESSAGE` | `Performing routine maintenance restart. You can rejoin in a little bit` | Player kick reason |
| `RESTART_SKIP_COUNTDOWN_IF_EMPTY` | `false` | Skip 10m countdown when 0 players are online |
| `ENABLE_MODRINTH_PACK_SYNC` | `false` | Enable/disable Modrinth URL updates in `server-resource-pack-manager.json` |
| `RESOURCE_PACK_CONFIG_FILE` | `/data/config/server-resource-pack-manager.json` | Path to `Server ResourcePack Manager` JSON config |
| `MODRINTH_PACK_TARGETS` | `""` | Comma-separated `slug_or_id\|loader\|match_mc\|file_regex` specs |
| `MODRINTH_PACK_SYNC_MODE` | `on_start` | `on_start`, `periodic`, or `both` |
| `MODRINTH_PACK_SYNC_INTERVAL_SECONDS` | `3600` | Cadence when `periodic` or `both` is used |
| `MC_VERSION` | `""` | Optional override; defaults to `.fabric-manifest.json` |

See [compose.example.yaml](compose.example.yaml) for a full Docker Compose example.
