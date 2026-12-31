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
6. Reserve fixed IPs on the Nest router for the Pi, the Lutron bridge, the
   Roku and the two Shelly plugs.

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
- **Shelly Plug US Gen4** x2 (washer 192.168.86.194, dryer 192.168.86.145):
  integration *Shelly*, not Matter. They only measure power; see "Laundry
  alerts" below.
- **Konnected GDO blaQ** (garage door controller): integration *ESPHome*,
  stock firmware. Details are in the private notes.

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
2026-12-20. The times are in the private notes.

The kitchen-screen buttons are `scene.dinner`, `scene.evening`,
`scene.good_night` (all 7 lamps off) and `script.all_speakers_off`. Entity
IDs were shortened when set up (`light.dining_chandelier`,
`media_player.kitchen_sonos`, `event.pico_living_on`, ...). Once they have run
correctly in HA, turn the Google versions off, and delete them after a few
days. Running both makes them fight over the lights.

## Laundry alerts

Set up 2026-12-25, tuned 2026-12-26. Each machine is plugged into a Shelly
Plug US Gen4, and HA sends a phone notification when its power use shows that
the load has finished. The exact entity IDs, the automation YAML and the wiring
notes are in the private notes.

The plugs are meters, not switches: **the relay stays on all the time**.
Shelly's 15 A / 1800 W rating is for resistive loads and we found no motor
rating, so the machine's own controls should start and stop the motor, never
the plug. The plugs are 120 V only: a 240 V electric dryer cannot use them.

### Setting up a plug

1. Plug it in **within a few inches of dockerhost**, with nothing plugged into
   it. HA finds it over the Pi's Bluetooth and offers to set up its Wi-Fi, so
   its temporary Wi-Fi network is not needed. From farther away HA found the
   plug, but the Wi-Fi scan failed.
2. Update the firmware until no stable update is left (it took two steps,
   1.7.99 → 2.0.3 → 2.2.2). Stay on the default firmware, not Zigbee.
3. Change these on the plug (its web page, or `/rpc`). The factory default is
   off after a power cut, which would leave the machine dead:

   | Setting | Value | RPC |
   |---|---|---|
   | State after power loss | on | `Switch.SetConfig` `initial_state: on` |
   | Physical button | detached | `PLUGS_UI.SetConfig` `controls."switch:0".in_mode: detached` |
   | Relay | on | `Switch.Set` `on: true` |

   Shelly cloud, the open access point, schedules and auto-off stay off. Leave
   the overload limits alone.
4. In HA, disable or hide the switch entity (it carries the device's name, not
   "switch"), and enable the temperature, voltage and current sensors, which
   are off by default.
5. Reserve its IP, then move it to the machine. No extension cord.

Ignore HA's offer to add the plugs through Matter: it would duplicate them and
needs a separate Matter server container.

### Automations

Made in `automations.yaml` (gitignored; it rides along in HA's backups):

| Automation | Starts tracking | Notifies |
|---|---|---|
| `washer_done` | above 10 W for 1 min | below 2 W for 2 min |
| `dryer_done` | above 10 W for 1 min | below 10 W for 1 min |
| `laundry_plug_hot` | n/a | plug above 140 °F for 1 min, or it reports overheating |

The numbers come from three washer and two dryer loads:

- **Washer:** about 7-12 W filling, 2.7 W soaking (flat for all of a 15 min
  soak), about 3 W in other pauses, about 1 W once finished. That is why the
  threshold is 2 W: at 3 W or more, a soak would give a false alert.
- **Dryer:** 240 W or more the whole time it runs, 0 W once stopped.
- **Plug temperature** (inside the case): 96-104 °F idle, up to 111 °F on the
  washer and 118 °F on the dryer. 140 °F is our own margin, not a Shelly limit.
- **Peaks:** 9.2 A when the washer starts to spin, 12.2 A for about a second
  when the dryer starts.

Tracking gives up after 4 hours. With a dryer's extended tumble on, the alert
could come early or more than once (not tested). The hot-plug notification was tested with **Run** on 2026-12-27, which always names the
washer; no plug has actually got that hot.

Reload automations only while both machines are idle. A reload or an HA restart
drops the load being tracked. To recover, choose **Run** on that machine's
automation while it is still running: it skips the start check and waits for the
finish.

## Home maintenance

Set up 2026-12-29. [Maintenance Supporter](https://github.com/iluebbe/maintenance_supporter),
a community integration, tracks recurring house jobs, their history and spare
parts. It adds a **Maintenance** page to HA's sidebar; add jobs and mark them
done there. HA is the only record of the jobs; they are not copied into this repo.

- Version: **2.129.1**, in `homeassistant/custom_components/maintenance_supporter/`
  on dockerhost (gitignored; HACS is not used). `maintenance_supporter.zip`
  SHA-256: `3e3cde6002ef670e26ceaa27157f43cab26caddc9f2ae9a02b1886955259fe70`.
- Reminders go to one phone's `notify.mobile_app_*` service. Due-soon and
  overdue reminders repeat weekly; quiet hours are 22:00-08:00. Tasks are re-checked every
  5 minutes, so a new task's first reminder is not instant.
- Its data is in `homeassistant/.storage/`.

Install or upgrade, while both laundry machines are idle (HA restarts):

1. Take an HA backup. Read the release notes for the versions in between.
2. Download `maintenance_supporter.zip` from the GitHub release and compare its
   SHA-256 with the digest shown there.
3. Unpack it into a new, empty `custom_components/maintenance_supporter/`. The
   zip has no top-level folder. Move an old version out of `custom_components/`
   first.
4. `docker compose restart homeassistant`, check the log, and update the version
   and checksum above.

Before upgrading HA itself, check that the integration supports the new version.
To remove it: export its data from the Maintenance page, delete its entries under
Settings → Devices & Services, delete the folder, restart HA.

## Operations

- Config edit: change `homeassistant/configuration.yaml`, `make ha-check`,
  then `docker compose restart homeassistant`. HTTP/proxy settings are not
  in that file; see "Why host networking" above.
- Upgrade: record the digest being replaced in a `# previous image (<version>)`
  comment under the live `image:` line, bump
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
- Thermostats: check for a C wire first; pick a model HA controls locally
  (Ecobee via HomeKit, or Matter).
