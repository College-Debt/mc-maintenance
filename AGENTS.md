# Agent Guidelines: `mc-maintenance`

Sidecar maintenance Docker image (`ghcr.io/college-debt/mc-maintenance`) for `itzg/minecraft-server` stacks.

## Architecture
- `Dockerfile`: `docker:cli` (Alpine) + `curl`, `jq`, `tzdata`. Multi-arch (`linux/amd64`, `linux/arm64`).
- `entrypoint.sh`: Signal handling (`SIGTERM`/`SIGINT`), environment loading (`ENV_FILE`), and main polling loop.
- `lib/*.sh`: Strictly POSIX `sh` modules (`shellcheck -s sh` clean; avoid `local` and bashisms):
  - `common.sh`: logging, `is_true`, `file_sha256`, `parse_iso_epoch`, `sleep_interruptible`, `load_env_file`.
  - `docker.sh`: container inspect, RCON helpers, `sleep_with_cancel`, `perform_restart`.
  - `whitelist.sh`: conditional `ETag` + `sha256sum` sync to `whitelist.json`.
  - `datapack.sh`: GitHub `releases/latest` watcher (tracks `DATAPACK_ASSET_NAME` metadata or `tag_name`).
  - `modrinth_packs.sh`: Modrinth API resolver updating `server-resource-pack-manager.json` in place (`cat > file` rather than `mv` so single-file bind mounts do not hit `EBUSY`).
  - `scheduler.sh`: daily `RESTART_TIME` check (`>= target && < target + 10m`) with `RESTART_COOLDOWN_SECONDS`.

## Verification
- Run `sh tests/test_logic.sh` after any script change.
- CI (`.github/workflows/docker-publish.yml`) runs `shellcheck` + `tests/test_logic.sh` and publishes multi-arch images to `ghcr.io/college-debt/mc-maintenance`.
