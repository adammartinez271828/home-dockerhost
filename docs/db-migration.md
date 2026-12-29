# Postgres major-version upgrade (recipes DB)

Dump, swap the data directory, restore. Run on the Pi from the repo root.
`djangouser` is the role (`-U`) and `djangodb` the database (`-d`); they are easy
to transpose, so copy the commands verbatim. Minor-version bumps (16.x to 16.y)
need none of this.

```sh
# freeze my images
docker image list
# copy image versions into docker-compose.yml as an extra image tag, commented out
docker pull

# dump the database
docker exec -i con_db_recipes pg_dumpall -U djangouser > backups/upgrade_backup.sql
./scripts/pg_extract.sh backups/upgrade_backup.sql djangodb >> backups/upgrade_backup_djangodb.sql

# shut down the database
docker compose stop db_recipes

# move the old database
mv postgresql postgresql.bak

# update
docker compose up -d db_recipes

# load my data back
cat backups/upgrade_backup_djangodb.sql | docker exec -i con_db_recipes psql -U djangouser -d djangodb

# restart
docker compose restart db_recipes
```

`scripts/pg_extract.sh <dump> <dbname>` slices one database out of a `pg_dumpall`
output.
