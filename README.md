# home-dockerhost

Config for our home server: recipes, a family dashboard on the kitchen wall,
smart-home control, and network and host monitoring, all self-hosted on a
Raspberry Pi 5 running Debian (`dockerhost` / `192.168.86.37`). A second Pi drives
the wall display. There's no application code here — the "code" is a
`docker-compose.yml` stack plus host-provisioning scripts and runbooks.

Each service is reachable on the LAN at its own friendly name over plain HTTP —
without a local DNS server.

## How it works

Two layers give you `http://recipes.local` instead of a bare IP:

1. **Name resolution — mDNS (`.local`).** The Pi runs `avahi-daemon`, and the
   `mdns-aliases` systemd service publishes one `.local` alias per service (all
   pointing at the Pi). mDNS is link-local multicast, so it's resolved locally
   by the OS (macOS/iOS natively, Linux via `nss-mdns`) and **never touches
   NextDNS or the router's DNS** — no local-DNS server needed.
2. **HTTP routing — Caddy.** Caddy binds host port `:80` and routes by `Host:`
   header (see `caddy/Caddyfile`) to each service over the internal Docker
   network, so the services publish no host ports themselves. Two exceptions: Home
   Assistant uses host networking for device discovery, which leaves its port 8123
   open on the LAN, and Kinboard binds two ports to `127.0.0.1` only.

```
client ──(mDNS: recipes.local → 192.168.86.37)──▶ Pi :80 ──▶ Caddy
                                                             └─(Host: recipes.local)─▶ web_recipes:80
```

> Plain HTTP only. `.local` names can't get a real CA cert, and self-signed
> would mean installing a root cert on every device — not worth it for a LAN.

## Services

| Name | What it is |
| --- | --- |
| `recipes.local` | recipe manager (Tandoor) |
| `kinboard.local` | family dashboard (Kinboard) |
| `home.local` | smart home (Home Assistant) |
| `beszel.local` | host and container monitoring (Beszel) |
| `smokeping.local` | network latency and packet loss (SmokePing) |
| `speedtest.local` | internet speed history (Speedtest Tracker) |

Containers in `docker-compose.yml` are prefixed `con_` and share the bridge network
`network_landockernet`, except Home Assistant and the Beszel agent, which use the
host's network.

- **caddy** — reverse proxy / network entrypoint (host port `:80`).
- **recipes** — a 2-container [Tandoor Recipes](https://github.com/vabene1111/recipes) 2.x
  deployment: `db_recipes` (Postgres 16) + `web_recipes` (the Tandoor image, whose
  built-in nginx serves the app, static and media on :80). Fronted by Caddy as `recipes.local`.
- **smokeping** — continuous latency + packet-loss grapher
  ([SmokePing](https://oss.oetiker.ch/smokeping/)). Pings WAN / gateway / DNS
  targets and renders RRD jitter graphs. Fronted by Caddy as `smokeping.local`
  (the bare host redirects to SmokePing's `/smokeping/smokeping.cgi`). Probe
  targets are the tracked `smokeping/Targets`; run `make smokeping-targets` to
  apply them. No secrets.
- **speedtest** — scheduled Ookla speedtests → download/upload/latency history
  ([Speedtest Tracker](https://github.com/alexjustesen/speedtest-tracker)).
  Fronted by Caddy as `speedtest.local`. Needs `env.d/speedtest.env` (an
  `APP_KEY` secret — copy from `speedtest.env.example` and generate the key).
- **beszel** — [Beszel](https://beszel.dev) monitoring for the host, every
  container and selected systemd units: a hub (`beszel`) plus an agent
  (`beszel_agent`), with a second agent on the kiosk. Needs `env.d/beszel.env`.
  Setup in [`docs/beszel.md`](docs/beszel.md).
- **homeassistant** — [Home Assistant](https://www.home-assistant.io), the
  smart-home hub for lights, speakers and TV. It also tracks recurring home
  maintenance, with phone reminders, through a community integration installed by
  hand. Only `homeassistant/configuration.yaml` is tracked. Setup in
  [`docs/home-assistant.md`](docs/home-assistant.md).
- **kinboard** — [Kinboard](https://github.com/svenger87/tiedenwerk) (renamed
  Tiedenwerk upstream), a family calendar, meal and chore dashboard. It is a
  separate compose project, run from the git submodule `kinboard/upstream` with
  the `make kinboard-*` targets. Install, upgrade and restore in
  [`kinboard/README.md`](kinboard/README.md).

### The kitchen kiosk

A Raspberry Pi 4 on the kitchen wall shows Kinboard full-screen on a portrait
monitor, in Chromium under the Cage compositor. It runs no containers; the scripts
and systemd units in `kiosk/` are deployed to it over ssh with `make kiosk-install`.
They turn the display off at night, restart a crashed browser and recover a dead
Wi-Fi link. The full build record is in [`kiosk/README.md`](kiosk/README.md).

## Setup on the Pi

```sh
git clone --recursive <this repo> ~/devel/home-dockerhost && cd ~/devel/home-dockerhost
sudo ./scripts/setup.sh                # once, on a fresh host: Docker, avahi, log rotation; reboot after
for s in recipes speedtest beszel; do cp env.d/$s.env.example env.d/$s.env; done
                                       # then fill them in (Beszel's KEY comes later, see below)
make ha-init                           # create Home Assistant's untracked include files
make up                                # bring up the stack
make mdns-install                      # install + enable the mDNS alias service (sudo)
```

Then from another device: `ping recipes.local` → `192.168.86.37`, and open
`http://recipes.local`.

A few pieces need more than that: Beszel's key exists only after its first start
([`docs/beszel.md`](docs/beszel.md)), Home Assistant must be told to trust Caddy
([`docs/home-assistant.md`](docs/home-assistant.md)), Kinboard is installed
separately ([`kinboard/README.md`](kinboard/README.md)), and so are the nightly
backups ([`docs/backup-restore.md`](docs/backup-restore.md)).

**Secrets** live in `env.d/<service>.env`, which is gitignored; commit changes to
the `.example` templates only. Never commit real env files.

## Common commands

A `Makefile` wraps the routine operations (run `make` to list them):

```sh
make up            # bring the whole stack up
make logs S=caddy  # follow logs for one service
make caddy-reload  # apply caddy/Caddyfile changes with no downtime
make mdns-restart  # re-publish after editing mdns-aliases/aliases
make backup-db     # dump the recipes Postgres DB into backups/
make backup-cloud  # dump + upload to Google Drive (nightly timer runs this)
make restore-test  # restore the newest cloud dump into a throwaway DB and show counts
make update        # pull newer images and re-up
make kinboard-up   # start / refresh the Kinboard stack
make kiosk-status  # check the kitchen kiosk
```

## Backups

A nightly job copies these to Google Drive with rclone:

- the recipes DB and its images (`mediafiles/`)
- the Kinboard DB and uploads, minus its stored integration credentials
- Home Assistant's own encrypted backups

A restore drill for the recipes DB never touches the live one. Setup, daily use and
the real-restore runbook are in [`docs/backup-restore.md`](docs/backup-restore.md);
Kinboard's restore is in [`kinboard/README.md`](kinboard/README.md).

## Local checks (pre-commit)

In place of CI, a committed `.githooks/pre-commit` validates changes locally:
a scan for MAC addresses and other private values, `shellcheck` on the shell
scripts and `docker compose config -q` on the stack. `.githooks/commit-msg` runs
the same private-value scan on the commit message and author.
Enable it once per clone:

```sh
make dev-setup   # enable the hook + check for shellcheck / docker compose
```

Each check skips gracefully if its tool isn't installed, and the compose check
falls back to the `env.d/*.env.example` templates when a real env file is absent — so
it works on a secret-less dev clone. `scripts/setup.sh` enables the hook on the
Pi automatically. Bypass once with `git commit --no-verify`.

## Adding a service

Three explicit edits (no auto-discovery):

1. **`docker-compose.yml`** — add the container on `network_landockernet` with
   **no host port**; give it `env.d/<name>.env` if it needs config.
2. **`caddy/Caddyfile`** — add `http://<name>.local { reverse_proxy <container>:<port> }`,
   then `make caddy-reload`.
3. **`mdns-aliases/aliases`** — add `<name>.local`, then `make mdns-restart`.

Where they apply, also: a committed `env.d/<name>.env.example` for its settings, a
`.gitignore` entry for its bind-mounted data, a row in the *Services* table above, and
`scripts/db-backup.sh` if its data should be backed up.

## Repo layout

| Path | What it is |
| --- | --- |
| `docker-compose.yml` | the service stack |
| `caddy/Caddyfile` | reverse-proxy host→container routing (dir is bind-mounted) |
| `kinboard/` | Kinboard: upstream submodule, host override and runbook |
| `kiosk/` | the kitchen kiosk's scripts, systemd units, installer and build record |
| `homeassistant/configuration.yaml` | the tracked part of Home Assistant's config |
| `smokeping/Targets` | tracked SmokePing probe list (`make smokeping-targets` to apply) |
| `env.d/` | per-service env files (`*.env` gitignored, `*.env.example` tracked) |
| `mdns-aliases/` | mDNS `.local` publisher: `aliases` list, script, systemd unit |
| `Makefile` | common lifecycle commands |
| `scripts/setup.sh` | one-time host bootstrap (Docker CE, log rotation, cgroup flags, pre-commit hook) |
| `scripts/dev-setup.sh` | dev-clone bootstrap: enable pre-commit hook + check tooling |
| `.githooks/` | git hooks: private-value scan, shellcheck, `docker compose config` |
| `scripts/db-backup.sh` | dump the recipes and Kinboard DBs; `--upload` ships them (+ media, uploads, Home Assistant backups) to the cloud remote |
| `scripts/db-restore.sh` | restore a dump into a throwaway DB (default) or, with `--live`, the real one |
| `scripts/backup-setup-rclone.sh` | one-time creation of the `gdrive-backup` rclone remote (needs your own Google OAuth client via `GDRIVE_CLIENT_ID`/`GDRIVE_CLIENT_SECRET` — see `docs/backup-restore.md`) |
| `cloud-backup/` | systemd service + timer for the nightly backup (`make backup-install`) |
| `docs/backup-restore.md` | backup & restore runbook |
| `docs/db-migration.md` | Postgres major-version upgrade runbook |
| `docs/beszel.md`, `docs/home-assistant.md` | setup and operations for those services |
| `docs/kiosk-history.md`, `docs/kinboard-history.md` | dated notes on past incidents and upgrades |
| `docs/kiosk-overnight-cpu-spin.md`, `docs/kiosk-wifi-silent-link-death.md` | full write-ups of two kiosk problems |
| `CLAUDE.md` | guidance for Claude Code in this repo |
| `.claude/settings.json` | shared Claude Code permission rules: no edits to the Kinboard submodule, ask before a live restore or a hook bypass |
| `.claude/skills/add-recipe/` | Claude Code skill that imports recipes into Tandoor |

## Notes

- **NextDNS** (cloud) handles general DNS; the Nest WiFi router has no local-DNS
  feature, which is why friendly names come from mDNS rather than DNS rewrites.
- **Android:** older versions don't resolve `.local` at all; Android 12+ usually
  can, but support is inconsistent across devices and browsers. Not relied on here
  (no important Android devices).
- Some details are deliberately left out. Hardware addresses and the Wi-Fi name
  appear as placeholders (`HomeWiFi`, `<router-bssid>`), and household notes live
  in a separate private repo, checked out at the gitignored `private/`. Nothing
  here needs it to run.
- Pi-hole, nginx-proxy-manager and dashy previously lived here (the first two
  superseded by NextDNS + Caddy); recover from git history if needed.
- When an image is upgraded, the digest it replaces is kept for rollback in a
  `# image: <name>@sha256:<digest>  # previous image (<version>)` comment under the live `image:`.
