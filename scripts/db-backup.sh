#!/bin/bash
# Dump the recipes Postgres DB and, with --upload, ship it to cloud storage.
# Runbook: docs/backup-restore.md.
#
#   scripts/db-backup.sh            dump to backups/recipes-<ts>.dump and prune
#                                   old local dumps (what `make backup-db` runs)
#   scripts/db-backup.sh --upload   ...then rclone the dump to
#                                   $RCLONE_REMOTE/db/daily, keep the first
#                                   dump of each month in db/monthly, copy
#                                   mediafiles/ (and env.d/ if BACKUP_ENV=1),
#                                   prune the remote per
#                                   retention, and ping $BACKUP_HEALTHCHECK_URL
#                                   (what the nightly cloud-backup.timer runs)
#
# Kinboard (kinboard/README.md) rides along: if its kinboard-db container is
# running, the same run also dumps it to backups/kinboard-<ts>.dump, uploads
# that under db/kinboard (same size check, same BACKUP_KEEP_DAYS retention)
# and `rclone copy`s its storage dir to storage-kinboard/. A missing Kinboard
# container only logs a warning; the Tandoor backup is never held hostage.
#
# Home Assistant (docs/home-assistant.md) makes its own backups (encrypted,
# scheduled in its UI) into homeassistant/backups/; --upload `rclone copy`s
# them to homeassistant/ on the remote and thins that folder by the same
# BACKUP_KEEP_DAYS. Turn off with BACKUP_HOMEASSISTANT=0.
#
# Dumps are pg_dump "custom" format (-Fc): compressed, restorable with
# pg_restore into any Postgres >= the dump's version, and convertible to plain
# SQL with `pg_restore -f -`. The dump is a consistent snapshot; nothing needs
# to be stopped. Config comes from env.d/backup.env and env.d/recipes.env.
set -euo pipefail

REPO_ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
cd "$REPO_ROOT"

upload=0
case "${1:-}" in
	--upload) upload=1 ;;
	'') ;;
	*) echo "usage: $0 [--upload]" >&2; exit 2 ;;
esac

log() { printf '%s db-backup: %s\n' "$(date '+%F %T')" "$*"; }
die() { log "ERROR: $*" >&2; exit 1; }

# env_get FILE KEY DEFAULT — read KEY=value from a dotenv-style file without
# sourcing it (comments/blank lines fine; last definition wins).
env_get() {
	local v
	v=$(grep -E "^$2=" "$1" 2>/dev/null | tail -n1 | cut -d= -f2-) || true
	printf '%s' "${v:-$3}"
}

DB_CONTAINER=${DB_CONTAINER:-con_db_recipes}
BACKUP_DIR=${BACKUP_DIR:-backups}
BACKUP_ENV_FILE=${BACKUP_ENV_FILE:-env.d/backup.env}
PGUSER=$(env_get env.d/recipes.env POSTGRES_USER djangouser)
PGDB=$(env_get env.d/recipes.env POSTGRES_DB djangodb)
LOCAL_KEEP_DAYS=$(env_get "$BACKUP_ENV_FILE" BACKUP_LOCAL_KEEP_DAYS 7)
HC_URL=$(env_get "$BACKUP_ENV_FILE" BACKUP_HEALTHCHECK_URL '')
# Kinboard: separate compose project (submodule kinboard/upstream), its own
# Postgres. supabase_admin is the superuser that can read every schema.
DO_KINBOARD=$(env_get "$BACKUP_ENV_FILE" BACKUP_KINBOARD 1)
KB_CONTAINER=${KB_CONTAINER:-kinboard-db}
KB_ENV_FILE=${KB_ENV_FILE:-kinboard/upstream/webapp/docker/.env}
KB_STORAGE_DIR=$(env_get "$BACKUP_ENV_FILE" BACKUP_KINBOARD_STORAGE_DIR \
	"$(env_get "$KB_ENV_FILE" DATA_DIR '')/storage")
DO_HA=$(env_get "$BACKUP_ENV_FILE" BACKUP_HOMEASSISTANT 1)
HA_BACKUP_DIR=${HA_BACKUP_DIR:-homeassistant/backups}

# Report the outcome to the (optional) healthcheck URL, whatever happens.
finish() {
	local rc=$?
	if [ -n "$HC_URL" ] && command -v curl >/dev/null 2>&1; then
		if [ "$rc" -eq 0 ]; then
			curl -fsS -m 10 --retry 3 -o /dev/null "$HC_URL" || true
		else
			curl -fsS -m 10 --retry 3 -o /dev/null "$HC_URL/fail" || true
		fi
	fi
	if [ "$rc" -eq 0 ]; then log "done"; else log "FAILED (exit $rc)"; fi
}
trap finish EXIT

# --- 1. dump -----------------------------------------------------------------
grep -qx true < <(docker inspect -f '{{.State.Running}}' "$DB_CONTAINER" 2>/dev/null) \
	|| die "container $DB_CONTAINER is not running"

ts=$(date +%Y%m%d-%H%M%S)
name="recipes-$ts.dump"
mkdir -p "$BACKUP_DIR"
part="$BACKUP_DIR/.$name.part"
log "dumping $PGDB from $DB_CONTAINER"
docker exec -i "$DB_CONTAINER" pg_dump -U "$PGUSER" -d "$PGDB" -Fc > "$part"
# A custom-format archive starts with the magic "PGDMP"; and pg_restore --list
# parses the whole table of contents, so together they catch a truncated dump.
[ "$(head -c5 "$part")" = "PGDMP" ] || die "dump is not a pg_dump custom-format archive"
docker exec -i "$DB_CONTAINER" pg_restore --list < "$part" > /dev/null \
	|| die "pg_restore --list rejected the dump"
mv "$part" "$BACKUP_DIR/$name"
size=$(stat -c %s "$BACKUP_DIR/$name")
log "wrote $BACKUP_DIR/$name ($size bytes)"

# --- 1b. dump kinboard (optional, never fatal for Tandoor) -------------------
# The kinboard dump is the whole `postgres` database (no -t): auth/storage
# schemas included, so a restore has everything the app expects, except the
# rows of integration_secrets: Kinboard keeps integration credentials there in
# plain text and the remote is not encrypted. Restore per kinboard/README.md:
# stack up first, then pg_restore --data-only, then re-enter those credentials.
kb_name=""
if [ "$DO_KINBOARD" = 1 ]; then
	if grep -qx true < <(docker inspect -f '{{.State.Running}}' "$KB_CONTAINER" 2>/dev/null); then
		kb_name="kinboard-$ts.dump"
		kb_part="$BACKUP_DIR/.$kb_name.part"
		log "dumping postgres from $KB_CONTAINER"
		docker exec -i "$KB_CONTAINER" pg_dump -U supabase_admin -F c \
			--exclude-table-data='*.integration_secrets' postgres > "$kb_part"
		[ "$(head -c5 "$kb_part")" = "PGDMP" ] || die "kinboard dump is not a pg_dump custom-format archive"
		kb_toc=$(docker exec -i "$KB_CONTAINER" pg_restore --list < "$kb_part") \
			|| die "pg_restore --list rejected the kinboard dump"
		# A rename upstream would make the exclusion above match nothing.
		grep -q ' TABLE [^ ]* integration_secrets ' <<<"$kb_toc" \
			|| log "WARNING: no integration_secrets table in the kinboard dump; check where credentials live now"
		mv "$kb_part" "$BACKUP_DIR/$kb_name"
		kb_size=$(stat -c %s "$BACKUP_DIR/$kb_name")
		log "wrote $BACKUP_DIR/$kb_name ($kb_size bytes)"
	else
		log "WARNING: container $KB_CONTAINER is not running; skipping the kinboard dump"
	fi
fi

# --- 2. prune local -----------------------------------------------------------
find "$BACKUP_DIR" -maxdepth 1 \( -name 'recipes-*.dump' -o -name 'kinboard-*.dump' \) -type f -mtime +"$LOCAL_KEEP_DAYS" -print -delete \
	| sed 's/^/pruned local: /' || true

[ "$upload" -eq 1 ] || exit 0

# --- 3. upload ----------------------------------------------------------------
command -v rclone >/dev/null 2>&1 || die "rclone not installed (curl -fsSL https://rclone.org/install.sh | sudo bash)"
REMOTE=$(env_get "$BACKUP_ENV_FILE" RCLONE_REMOTE '')
[ -n "$REMOTE" ] || die "RCLONE_REMOTE not set in $BACKUP_ENV_FILE (copy env.d/backup.env.example)"
KEEP_DAYS=$(env_get "$BACKUP_ENV_FILE" BACKUP_KEEP_DAYS 30)
KEEP_MONTHLY_DAYS=$(env_get "$BACKUP_ENV_FILE" BACKUP_KEEP_MONTHLY_DAYS 400)
DO_MEDIA=$(env_get "$BACKUP_ENV_FILE" BACKUP_MEDIA 1)
DO_ENV=$(env_get "$BACKUP_ENV_FILE" BACKUP_ENV 0)

# rpath SUBPATH — join $REMOTE ("name:" or "name:dir") with a subpath.
rpath() {
	case "${REMOTE%/}" in
		*:) printf '%s%s' "${REMOTE%/}" "$1" ;;
		*)  printf '%s/%s' "${REMOTE%/}" "$1" ;;
	esac
}

log "uploading $name to $(rpath db/daily)"
rclone copyto "$BACKUP_DIR/$name" "$(rpath "db/daily/$name")"
# rclone already md5-checks Drive uploads; this catches a wrong path or a partial file.
rsize=$(rclone lsf --format s "$(rpath "db/daily/$name")")
[ "$rsize" = "$size" ] || die "remote size ($rsize) != local size ($size) for $name"
log "verified remote copy ($rsize bytes)"

# First dump of the month is also kept under db/monthly (server-side copy).
month=${ts:0:6}
if ! grep -q "^recipes-$month" < <(rclone lsf "$(rpath db/monthly)" 2>/dev/null); then
	log "keeping $name as this month's long-term copy"
	rclone copyto "$(rpath "db/daily/$name")" "$(rpath "db/monthly/$name")"
fi

# Kinboard dump: flat db/kinboard/, one per run, same retention as db/daily.
if [ -n "$kb_name" ]; then
	log "uploading $kb_name to $(rpath db/kinboard)"
	rclone copyto "$BACKUP_DIR/$kb_name" "$(rpath "db/kinboard/$kb_name")"
	kb_rsize=$(rclone lsf --format s "$(rpath "db/kinboard/$kb_name")")
	[ "$kb_rsize" = "$kb_size" ] || die "remote size ($kb_rsize) != local size ($kb_size) for $kb_name"
	log "verified remote copy ($kb_rsize bytes)"
	# Uploaded files (Supabase storage bind mount): `copy`, never `sync`, as for mediafiles.
	if [ -d "$KB_STORAGE_DIR" ] && [ -n "$(ls -A "$KB_STORAGE_DIR" 2>/dev/null)" ]; then
		log "copying $KB_STORAGE_DIR/"
		rclone copy --transfers 4 "$KB_STORAGE_DIR" "$(rpath storage-kinboard)"
	else
		log "$KB_STORAGE_DIR missing or empty; skipping"
	fi
fi

# mediafiles: `copy`, not `sync`, so a missing/empty bind mount or a bad day
# can never delete images from the remote. Orphans are cheap; losses aren't.
if [ "$DO_MEDIA" = 1 ]; then
	if [ -d mediafiles ] && [ -n "$(ls -A mediafiles 2>/dev/null)" ]; then
		log "copying mediafiles/"
		rclone copy --transfers 4 mediafiles "$(rpath mediafiles)"
	else
		log "mediafiles/ missing or empty; skipping"
	fi
fi

# Home Assistant: its backups are already encrypted .tar files (key held by
# the user), so they go up as-is. `copy`, so a bad day never deletes remote ones.
ha_copied=0
if [ "$DO_HA" = 1 ]; then
	if [ -n "$(find "$HA_BACKUP_DIR" -maxdepth 1 -name '*.tar' 2>/dev/null | head -n1)" ]; then
		log "copying $HA_BACKUP_DIR/*.tar"
		rclone copy --include '*.tar' "$HA_BACKUP_DIR" "$(rpath homeassistant)"
		ha_copied=1
	else
		log "no Home Assistant backups in $HA_BACKUP_DIR; skipping"
	fi
fi

if [ "$DO_ENV" = 1 ]; then
	log "copying env.d/ (contains secrets; BACKUP_ENV=1 opted in)"
	rclone copy env.d "$(rpath env.d)"
fi

# Prune only after a verified upload, so a broken run can't thin the remote.
log "pruning remote: daily > ${KEEP_DAYS}d, monthly > ${KEEP_MONTHLY_DAYS}d"
rclone delete --min-age "${KEEP_DAYS}d" "$(rpath db/daily)"
rclone delete --min-age "${KEEP_MONTHLY_DAYS}d" "$(rpath db/monthly)"
log "remote now holds $(rclone lsf "$(rpath db/daily)" | wc -l) daily, $(rclone lsf "$(rpath db/monthly)" | wc -l) monthly dumps"
# Home Assistant's folder is only thinned on a run that just copied backups up.
if [ "$ha_copied" = 1 ]; then
	rclone delete --min-age "${KEEP_DAYS}d" "$(rpath homeassistant)"
	log "remote now holds $(rclone lsf "$(rpath homeassistant)" | wc -l) Home Assistant backups"
fi
# Kinboard's folder is only thinned on a run that just verified a new kinboard upload.
if [ -n "$kb_name" ]; then
	rclone delete --min-age "${KEEP_DAYS}d" "$(rpath db/kinboard)"
	log "remote now holds $(rclone lsf "$(rpath db/kinboard)" | wc -l) kinboard dumps"
fi
