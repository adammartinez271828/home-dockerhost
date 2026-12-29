# CLAUDE.md

Guidance for agents working in this repo. `README.md` is the overview for people: the
services, name resolution, first setup and the repo layout.

## What this is

The declarative config of a self-hosted home server: a `docker-compose.yml` stack, its
Caddy and mDNS routing, host-provisioning scripts, and runbooks. There is no application
source, no build and no test suite. Two Raspberry Pis run what is described here:

- **`dockerhost`** ("the Pi", a Pi 5) runs the containers from its own clone of this repo
  at `~/devel/home-dockerhost`.
- **`kitchen-kiosk`** (a Pi 4) shows the Kinboard dashboard on a wall display. It has no
  clone; `kiosk/install.sh` copies files to it over ssh.

Any other clone is a dev clone: edit and check there, but the stack does not run there.
`make` targets act on the machine they run on, so run them on `dockerhost`, except
`make kiosk-*`, which reach the kiosk over ssh, and `make dev-setup`, which is for dev clones.

## Checking a change

```sh
git add <the files you changed>
.githooks/pre-commit       # scan for private values, shellcheck, docker compose config -q
```

The hook scans tracked and staged content, so stage first. It also runs on every commit
once enabled (`make dev-setup`, once per clone), together with `.githooks/commit-msg`,
which scans the message and author. A check whose tool is missing prints "skipped"; that is
not a pass. Nothing checks `caddy/Caddyfile` or the systemd units before they are applied,
so reread those edits. Add a new shell script without a `.sh` suffix to the `shellcheck`
line in `.githooks/pre-commit`.

A commit deploys nothing. To deploy, pull on the target host and run the matching target
there. That changes services the household is using, so do it only when the user asks.

| Changed | Apply on `dockerhost` with |
| --- | --- |
| `docker-compose.yml`, `env.d/*.env` | `make up` |
| `caddy/Caddyfile` | `make caddy-reload` |
| `mdns-aliases/aliases` | `make mdns-restart` |
| `smokeping/Targets` | `make smokeping-targets` |
| `homeassistant/configuration.yaml` | `make ha-check`, then `docker compose restart homeassistant` |
| `kinboard/` | see `kinboard/README.md` |
| `kiosk/` | from a dev clone: `make kiosk-install` (`R=1` also restarts the display) |

`make help` lists every target.

## Where to read more

| Before you touch | Read |
| --- | --- |
| Beszel (monitoring hub and agents) | `docs/beszel.md` |
| Home Assistant, or its proxy and network settings | `docs/home-assistant.md` |
| Kinboard, its submodule, or its database | `kinboard/README.md` |
| the kiosk | `kiosk/CLAUDE.md`, then the matching section of `kiosk/README.md`; for a fault, `docs/kiosk-history.md` |
| backup or restore scripts, or any restore | `docs/backup-restore.md` |
| a Postgres major-version upgrade | `docs/db-migration.md` |
| recipes in Tandoor (adding or editing) | the `add-recipe` skill in `.claude/skills/add-recipe/` |

## Conventions

- **Adding a service** takes three edits: the container, the Caddy block and the mDNS alias.
  Follow *Adding a service* in `README.md`, which also lists the supporting files.
- **Only Caddy publishes a host port.** Containers are named `con_*`, share the network
  `network_landockernet`, and are reached through Caddy by `Host:` header. Accepted
  exceptions: Home Assistant and the Beszel agent use the host's network (so Home
  Assistant's port 8123 is open on the LAN), and Kinboard binds two ports to `127.0.0.1`.
- **`.local` names are mDNS, not DNS.** The router has no local DNS and NextDNS is in the
  cloud. Containers cannot resolve `.local`; server-side URLs use the Pi's IP, for example
  `http://192.168.86.37:8123` for Home Assistant.
- **Mount the `caddy/` directory, not the Caddyfile.** A single-file mount keeps the old
  inode after `git pull`, and reloads then silently do nothing.
- **Kinboard keeps its old name here.** Upstream renamed it Tiedenwerk at 1.50; this install
  keeps the `kinboard-*` containers, `KINBOARD_TAG` and `kinboard.local`. It is a separate
  compose project, run from the submodule `kinboard/upstream`.
- **Kinboard's submodule and image tag move together.** After a pull that moves the submodule,
  run `git submodule update --init`.
- **Rollback digests.** When bumping an image, record the digest and version being replaced
  in the comment under the live `image:` line:
  `# image: <name>@sha256:<digest>  # previous image (<version>)`. Get the digest on the Pi,
  before the bump, with `docker images --digests`.
- **Beszel versions move in step:** both image tags in `docker-compose.yml` plus
  `AGENT_VERSION` and `AGENT_SHA256` in `kiosk/install-beszel-agent.sh`.
- **Secrets** go in `env.d/<name>.env` (gitignored). Document new settings in the committed
  `env.d/<name>.env.example`. Kinboard's real `.env` is inside the submodule instead.
- **Shell comments:** do not start one with `# shellcheck` unless it is a directive;
  shellcheck parses it as one and fails.
- **Plans** go in `docs/plans/`, or in `private/docs/` if they describe the house or household.

## This repo is public

- Anything that locates or describes the house or the people in it, hardware addresses, the
  Wi-Fi network name, and planning or meal notes go in `private/`: a separate private git
  repo, gitignored here and committed with `git -C private ...`.
- Public files use placeholders such as `HomeWiFi` and `<router-bssid>`. The real values are
  in `private/replacements.txt`.
- The hooks refuse MAC addresses and the strings in `private/blocked.txt`. They cannot judge
  prose, so reread what you wrote before pushing. Add each new sensitive value to
  `private/blocked.txt`.
- Without `private/` the hooks check only for MAC addresses. On a clone used for editing, run
  `git clone git@github.com:adammartinez271828/home-dockerhost-private.git private` from the
  repo root. The Pi does not have it and does not need it.

## Do not

- **Stage with `git add -A` or commit with `-a`.** A clone whose submodule checkout is behind
  shows `kinboard/upstream` as modified, and committing that moves Kinboard's pin backwards.
- **Edit files inside `kinboard/upstream`.** It is upstream's code. Host changes go in
  `kinboard/docker-compose.override.yml`. `.claude/settings.json` denies such edits, which
  includes Kinboard's `.env` in there: the user edits that by hand.
- **Test a restore against the live database.** `make restore-test` uses a throwaway
  container. `scripts/db-restore.sh --live` replaces the household's data.
- **Bump Tandoor (`web_recipes`) without `make backup-db` first.** Its migrations are
  one-way; rollback is the old image plus `scripts/db-restore.sh --live` with that dump.
  Kinboard's migrations are forward-only too: `make backup-cloud` first.
- **Change `rclone copy` to `rclone sync` in the backup scripts.** An empty source
  directory would then delete the remote copy.
- **Run `scripts/setup.sh` on a host that is already set up.** It is the one-time root
  bootstrap: it upgrades packages and edits the kernel command line.
- **Bypass the hooks with `--no-verify`.** They are what keeps private values out of a
  public repo. The bypass mentioned in `README.md` and the hook's output is for the user.
