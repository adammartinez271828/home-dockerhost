# Kinboard: past upgrades and incidents

Moved out of `kinboard/README.md`, which describes the install as it is now. "This repo's
side" and "the override" refer to `kinboard/docker-compose.override.yml`.

## 1.17.0 → 1.51.0 (renamed Tiedenwerk), 2026-12-20

Upstream renamed the project **Tiedenwerk** at 1.50.0 (the jump from 1.17 is
deliberate; there was no stable 1.18 to 1.49) and moved to
`github.com/svenger87/tiedenwerk` (`.gitmodules` follows; the old URL redirects).
The image is now `ghcr.io/svenger87/tiedenwerk:${TIEDENWERK_TAG:-${KINBOARD_TAG}}`.
This install needed no change beyond the tag: it keeps the `kinboard-*`
containers, `PROJECT_NAME=kinboard`, `KINBOARD_TAG`, the override and Caddy
route. Ten migrations (094-107) ran on start, including a schema rename
(`kinboard` -> `tiedenwerk`, old names kept as views) and a security change that
hides device identifiers and Google tokens from other devices. Palette resets to
Tiedenwerk's own (Settings -> Design -> Neutral tone brings Sand back); licence
is AGPL-3.0 from 1.50. Rollback to 1.17.0: re-checkout the old submodule commit
and tag; migrations are additive so it should run on the new schema, but
Settings -> Devices may not load there, so keep the pre-upgrade dump
(`backups/kinboard-20261220-144754.dump`, also on the cloud remote) handy.

## 1.13.0 → 1.17.0 (Kong retired), 2026-11-26

1.15 shrank the stack from eleven containers to six and put everything on the
webapp's port. This repo's side: the override lost its `kong:` block (compose
refuses to start with it), Caddy went from a path split to a single
`reverse_proxy kinboard-webapp:3000`, and `start.sh up` removed the retired
containers (`--remove-orphans`). The backup needed no change: same
`kinboard-db` container and `supabase_admin` role, and `~/kinboard-data/storage`
holds both the old and the new file layout. Rollback to 1.13.0 additionally
needs the old Caddyfile and override from git history.

## meal_plans realtime write storm (fixed upstream)

Up to v1.12.0, `useMealPlan()` upserted the week's `meal_plans` row on every
read, and `use-realtime.ts` answered every `meal_plans` event by refetching,
so two open clients drove each other into an UPDATE storm (2.4 M UPDATEs on 5
rows by 2026-09-23, peaking at 405/s, pushing the kiosk to ~1.6 of 1.8 GB and
contributing to its page crashes; see `docs/kiosk-history.md`, *Gotchas hit on
2026-09-23*). From 2026-09-23 to the 1.13.0 upgrade this repo carried a local
migration (`kinboard/migration_zzzzz_local_meal_plans_realtime.sql`, mounted
by the override) that dropped `meal_plans` from the realtime publication on
every start. Upstream fixed the cause in v1.12.1 (#287: reads no longer
write; a row is only inserted, `DO NOTHING` on conflict, when a meal is
added), so the override was removed at 1.13.0; recover it from git history
if the storm ever returns. To check:
`select n_tup_upd from pg_stat_user_tables where relname='meal_plans'` with
two browsers open should barely move over a few minutes.
