# Postgres major-version upgrade (recipes DB)

For a new major version (16 to 17, say) of `db_recipes`, whose data directory the new
version cannot read. Minor bumps (16.x to 16.y) need none of this. Kinboard's database is
separate and follows upstream's releases (`kinboard/README.md`).

Rehearsed on 2026-12-28 with a copy of the real data in an isolated compose project:
16 to 17 and 16 to 18, both including the rollback.

Run on the Pi from the repo root. Recipes are offline from step 1 until step 4 ends. First
check that the installed Tandoor version supports the new Postgres version.

## Upgrade

1. Stop the app, so nothing is written after the dump, and dump. `backup-cloud` also puts a
   copy off the host.

   ```sh
   docker compose stop web_recipes
   make backup-cloud
   ls -t backups/recipes-*.dump | head -1      # the <dump> used below
   ```

2. Restore that dump into a throwaway container of the new version. The two rows of counts
   must match. If not, stop here: `docker compose start web_recipes` puts things back.

   ```sh
   RESTORE_IMAGE=postgres:17-alpine ./scripts/db-restore.sh <dump> --rm
   ```

3. Set the old data directory aside and start the new version on an empty one.

   ```sh
   docker compose stop db_recipes
   mv postgresql postgresql.bak
   ```

   In `docker-compose.yml`, set the new `image:` tag on `db_recipes` and record the old digest
   as the previous image. **From Postgres 18 on**, also change the volume to
   `./postgresql:/var/lib/postgresql` (no `/data`): the image keeps its data in a versioned
   subdirectory there.

   ```sh
   docker compose up -d db_recipes
   docker compose logs -f db_recipes           # wait for "PostgreSQL init process complete", then Ctrl-C
   ```

   Wait for that line even if the container is already "healthy": the health check also
   passes on the temporary server that runs during initialisation.

4. Restore into it. This asks for confirmation, starts `web_recipes` and prints the counts,
   which must match step 2.

   ```sh
   ./scripts/db-restore.sh <dump> --live
   docker exec con_db_recipes vacuumdb -U djangouser -d djangodb --analyze-only
   ```

   `djangouser` is the role (`-U`) and `djangodb` the database (`-d`); they are easy to swap.

5. Open `http://recipes.local`, check recipes, images and login, then commit the compose
   change. Delete `postgresql.bak` (needs `sudo`) after a week or so of normal use.

## Rollback

The old data directory is untouched. Recipes edited since step 4 are lost.

```sh
docker compose stop web_recipes db_recipes
mv postgresql postgresql.new
mv postgresql.bak postgresql
# in docker-compose.yml, restore the old image tag (and the old volume line, if changed)
docker compose up -d
```
