# Structure review, 2026-12-28

Follow-up work from a structural review of this repo. Each item stands alone. Check any
change with `git add <files> && .githooks/pre-commit`. Delete an item when it is done, and
the file when it is empty.

## 1. Bring the Postgres major-upgrade runbook up to date

- **Problem:** the runbook predates the current stack and can lose data or stall.
- **Evidence:** `docs/db-migration.md` dumps while `web_recipes` is still running, so writes
  after the dump are lost. It loads the dump straight after `up -d`, before Postgres is
  ready. It uses `pg_dumpall` plus `scripts/pg_extract.sh`, while `scripts/db-backup.sh` and
  `scripts/db-restore.sh` already make and restore custom-format dumps.
- **Change:** rewrite it around the existing scripts.
- **Steps:**
  1. Read both scripts, in particular what `--live` does and which image `db-restore.sh`
     uses for its throwaway container.
  2. Write the sequence: stop `web_recipes`; `make backup-db`; restore that dump into a
     throwaway container running the new major version; stop `db_recipes`; move `postgresql/`
     aside; bump the image; `docker compose up -d --wait db_recipes`; restore with `--live`;
     start `web_recipes`; compare row counts.
  3. Add the rollback: old image plus the moved data directory.
  4. If `scripts/pg_extract.sh` is then unused, remove it and its mentions in `README.md`,
     `docs/backup-restore.md` and `docs/db-migration.md`.
- **Verify:** rehearse on a throwaway container and volume, never on the live data directory.
- **Risk:** high if followed unrehearsed, none until then.
- **Size:** half a day with the rehearsal.

## 2. Make the rollback digest comments unambiguous

- **Problem:** `# current image` beside an `image:` line reads as the digest of the running
  version, but by convention it is the version that was replaced.
- **Evidence:** `docker-compose.yml`. The `web_recipes` comment names 2.7.8 beside a live
  2.7.10. `homeassistant` has had only one version, so its digest cannot be a previous one.
  `docs/beszel.md` says to record the pulled digest in one section and the previous one in another.
- **Change:** use `# previous image (<version>)`.
- **Steps:**
  1. For each service, find the replaced version with `git log -p -- docker-compose.yml`.
  2. Confirm that the digest belongs to that version, for example with
     `docker buildx imagetools inspect <image>:<old tag>`.
  3. Relabel the comments. Drop the Home Assistant one or label it as the running version.
  4. Update the wording in `CLAUDE.md`, `README.md`, `docs/beszel.md` and `docs/home-assistant.md`.
- **Verify:** `docker compose config -q`; every commented digest names a version.
- **Risk:** low, comments only. A wrong label would mislead a rollback, hence step 2.
- **Size:** one hour.

## 3. Separate the runbooks from their incident history

- **Problem:** someone looking for a procedure has to read past dated incidents.
- **Evidence:** `kiosk/README.md` is over 580 lines and ends with five dated "Gotcha" sections.
  `kinboard/README.md` has three "History" sections between *Upgrade* and *Backup and restore*.
- **Change:** move the dated sections to `docs/kiosk-history.md` and `docs/kinboard-history.md`.
- **Steps:**
  1. Move the sections verbatim.
  2. Where one holds a rule that still applies, state the rule in one line in the runbook. Examples:
     the forced HDMI connector, the scale nudge after screen-on, the cloud-init hosts template,
     and Kinboard's 1.17.0 rollback note.
  3. Fix references by section title: search for "Gotcha", "gotcha" and "History" in `kiosk/`,
     `kinboard/`, `docs/` and `Makefile`.
- **Verify:** every section title that is referred to exists; no fact is missing from the diff.
- **Risk:** low; the danger is losing a fact, so move first and trim later.
- **Size:** two hours.

## 4. List the kiosk's files once in install.sh

- **Problem:** adding a kiosk file means editing three lists, and a missed one fails halfway
  through an install or leaves the file out.
- **Evidence:** `kiosk/install.sh` names every file in the existence check, the `scp` command
  and the `sudo install` lines.
- **Change:** one table of source, destination and mode that drives all three.
- **Steps:** add the table; build the check, the copy and the remote commands from it; leave
  the special cases (defaults file, HDMI pin, enabling units) as they are; update
  `kiosk/CLAUDE.md`.
- **Verify:** shellcheck; print the generated remote commands and compare them with today's
  list; then `make kiosk-install` with the user's agreement and `make kiosk-status`.
- **Risk:** medium; it is the only deploy path to the kiosk.
- **Size:** two to three hours.

## 5. Enforce the hard rules with Claude Code permissions

- **Problem:** the rules that matter most in `CLAUDE.md` are prose only.
- **Evidence:** the repo has no `.claude/settings.json`. See *Do not* in `CLAUDE.md`.
- **Change:** a committed `.claude/settings.json` that denies edits under `kinboard/upstream/`
  and asks before `scripts/db-restore.sh` with `--live` and before `git commit --no-verify`.
- **Steps:** agree the list with the user; check the rule syntax in the Claude Code
  permissions documentation; add the file.
- **Verify:** in a new session, try an edit under `kinboard/upstream/` and confirm it is refused.
- **Risk:** low. Command patterns can be worded around, so keep the prose rules.
- **Size:** half an hour.
