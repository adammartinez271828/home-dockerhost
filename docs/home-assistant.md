# Home Assistant

Home Assistant (HA) is the smart-home hub on dockerhost. It talks to the
devices on the LAN, and Kinboard shows a chosen few of them on the kitchen
kiosk (Settings → Home Assistant in Kinboard). Apple Home and Google Home keep
working beside it; nothing was moved out of them except the lighting
schedules (see below).

- Container: `con_homeassistant` (`ghcr.io/home-assistant/home-assistant`,
  pinned in `docker-compose.yml`).
- UI: `http://home.local` (through Caddy), or `http://192.168.86.37:8123`
  directly.
- Config: `homeassistant/` (bind mount). Only `configuration.yaml` is tracked.
  The rest (`.storage/`, the database, `backups/`, `secrets.yaml`, UI-made
  automations/scripts/scenes) is gitignored runtime state.

## Why host networking

HA runs with `network_mode: host`, like the Beszel agent. Discovery uses
mDNS/SSDP multicast, which does not cross a Docker bridge, and Sonos pushes
state changes back to HA on TCP 1400 (without that, HA falls back to slow
polling). The cost is that port 8123 is open on the LAN: the second exception,
after Kinboard's loopback-only ports, to "only Caddy publishes a port".

Caddy is on `network_landockernet` and reaches HA at
`host.docker.internal:8123` (`extra_hosts: host-gateway` on the caddy
service). Requests therefore arrive from 172.18.0.0/16, which must be a
trusted proxy in HA, or `home.local` returns **400: Bad Request** (HA logs
"A request from a reverse proxy was received from 172.18.0.x, but your HTTP
integration is not set-up for reverse proxies").

Since HA 2026.x the HTTP settings (proxy, port, SSL) are **not** read from
`configuration.yaml`: they live in `.storage/http` and are edited under
Settings → System → Network. A YAML `http:` block is imported once and then
ignored. Every change is a trial: HA restarts with it, and unless it is
confirmed within 5 minutes HA reverts to the last confirmed settings and
restarts again. (The first deploy hit exactly this: the YAML proxy settings
were imported as a trial, nobody could confirm them before onboarding, and
they were reverted.) If the compose network's subnet ever changes
(`docker network inspect network_landockernet`), update the trusted proxy
there.

Containers cannot resolve `.local` names, so anything server-side that talks
to HA (Kinboard's server) uses `http://192.168.86.37:8123`.

## First-time setup

1. `make ha-init` (creates the gitignored include files), then `make up`.
2. `make mdns-restart` (publishes `home.local`), `make caddy-reload`.
3. Open `http://192.168.86.37:8123` (directly, not `home.local`, which
   gives 400 until step 4) and create the owner account. The user does this:
   it sets a password.
4. Settings → System → Network → reverse proxy: turn on X-Forwarded-For and
   add trusted proxy `172.18.0.0/16`, save. HA restarts. Within 5 minutes,
   open `http://home.local`, sign in, and confirm the new settings when HA
   asks (otherwise it reverts).
5. Settings → System → Backups: turn on automatic backups (daily, keep about
   7). HA encrypts them; **save the encryption key somewhere safe** (a password
   manager). Without it the backups cannot be restored. The nightly
   `cloud-backup` run copies the `.tar` files to `homeassistant/` on the
   remote (`BACKUP_HOMEASSISTANT` in `env.d/backup.env`).
6. Reserve fixed IPs on the Nest router for the Pi, the Lutron bridge and the
   Roku.

## Devices

All of these are local (no cloud account in HA):

- **Lutron Caséta Smart Bridge 2** (L-BDG2), 192.168.86.25: integration
  *Lutron Caséta*. Pairing needs a press of the small button on the back of
  the bridge within 30 s; no Lutron app or account. Seven lamps; entity names
  come from the names stored in the bridge.
- **Sonos** (Kitchen One, TV Beam, Rumpus Room, Dining Room): integration
  *Sonos*, discovered automatically.
- **Roku TV**, 192.168.86.220: integration *Roku*.
- **HomePod mini** (Primary Bedroom): integration *Apple TV*. Media control
  only. It stays Apple Home's hub; do not remove it from Apple Home.

Not connected: the two Honeywell thermostats (T4 Pro for the AC, an older
touchscreen for the boiler) have no network connection. The EcoQube radon
monitor only works through Ecosense's cloud and a community add-on (HACS),
which HA Container does not ship; that is a later, optional step.

## Kinboard

1. In HA: Settings → People → add a person `kinboard` with **Allow login**
   on and **Administrator** off. Sign in as it, then profile → Security →
   Long-lived access tokens → create one.
2. In Kinboard: Settings → Home Assistant, URL `http://192.168.86.37:8123`,
   paste the token, Connect.
3. Kitchen screen: one room with the Dinner, Evening and Good Night scenes
   and the Kitchen Sonos. No light tiles: the wall switches are next to the
   kiosk.

## Lighting schedules

The Google Home lighting schedules were rebuilt as HA automations on
2026-12-20, all daily, each with an on time and an off time:

- `automation.dinner_lighting`: 17:00 dining table lamp 100% and chandelier
  50%; 20:00 both off.
- `automation.evening_lighting`: 17:00 living room floor lamp (Google calls it
  "Family Room") and sconces 50%; 23:00 off (on time moved from 18:00 on
  2026-12-23).
- `automation.morning_lighting`: the same lamps, 07:00 to 08:30.
- `automation.rose_s_night_lamp`: Rose's table lamp 33%, 20:30 to 08:00.
- `automation.primary_bedroom_lamp`: added 2026-12-21 (not from Google);
  primary bedroom floor lamp 50% at sunset, off at 22:15.

The kitchen-screen buttons are `scene.dinner`, `scene.evening`,
`scene.good_night` (all 7 lamps off) and `script.all_speakers_off`. Entity
IDs were shortened when set up (`light.dining_chandelier`,
`media_player.kitchen_sonos`, `event.pico_living_on`, ...). Once they have run
correctly in HA, turn the Google versions off, and delete them after a few
days. Running both makes them fight over the lights.

## Operations

- Config edit: change `homeassistant/configuration.yaml`, `make ha-check`,
  then `docker compose restart homeassistant`. HTTP/proxy settings are not
  in that file; see "Why host networking" above.
- Upgrade: record the current digest as the commented `# image:` line, bump
  the tag, `make up`. Take an HA backup first (Settings → System → Backups →
  Back up now); HA migrates its database forward on upgrade.
- Logs: `make logs S=homeassistant`. Beszel shows the container's health.
- Restore: on a fresh HA, the onboarding screen offers "Restore from backup"
  (needs the encryption key). Fetch the `.tar` from `homeassistant/` on the
  remote with `rclone copy`.

## Later

- Remote access over Tailscale on the Pi (not in a container;
  `--accept-dns=false`). `.local` names do not work over it; use the
  Tailscale name or `tailscale serve`, and add the proxy as a
  trusted proxy under Settings → System → Network. Never forward a router port to HA.
- Locks: prefer Matter-over-Thread. The HomePod and Nest routers are already
  Thread border routers; HA would need a Matter server container beside it.
- Garage: OpenGarage has a built-in HA integration that works locally.
- Thermostats: check for a C wire first; pick a model HA controls locally
  (Ecobee via HomeKit, or Matter).
