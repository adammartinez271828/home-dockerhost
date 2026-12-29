# Kitchen kiosk: past incidents

Dated notes moved out of `kiosk/README.md`, which describes the kiosk as it is now. They
record what was true on the day. `desk$` and `kiosk$` conventions, unit names and settings are
explained there.

## Gotcha hit on 2026-09-10: the screen-off schedule flashed the display back on every minute

Symptom: inside the off window the monitor woke every minute for ~45 s showing
the page sideways and washed out, then went dark again. The journal had
`HDMI-A-1 off` from the timer 420 times in one night. Cause: ~14 s after
losing signal the BenQ pulses its hotplug line as it enters standby
(`udevadm monitor` shows two DRM `change` uevents 70–225 ms apart); wlroots
treats that as unplug + replug, destroys the output and creates a fresh one,
and Cage enables it at transform normal / scale 1. The next minute tick
turned it off again, and round it went. Fix: force the connector status to
"connected" so wlroots never sees a disconnect — `video=HDMI-A-1:e` on the
kernel command line (`/boot/firmware/cmdline.txt`, backup alongside as
`cmdline.txt.bak-2026-09-11`), which `install.sh` now maintains; for the
running kernel the same is `echo on | sudo tee
/sys/kernel/debug/dri/1/HDMI-A-1/force`. Verified: after the pin the pulse
still fires but `wlr-randr` keeps `Enabled: no` through it. Side effect:
a real unplug no longer destroys the output either, so the replug just
resumes; the geometry-drift self-heal in `kinboard-kiosk-screen auto` stays
as belt and braces. Test it with `make kiosk-screen S=off` and watch
`make kiosk-screen` for a minute; the timer flips it back on at the next tick
during the day, so read the `enabled=` line before that.

## Gotcha hit on 2026-09-12: the morning picture was grainy (Chromium at 1x)

After the screen came back at 06:00 every edge was a soft staircase, as if
the page were rendered at a third of the resolution. It was: while the
output is disabled Chromium's surface sits on no output, so Chromium drops
to scale 1, and re-entering the output at scale 3 does not make it redraw.
Cage then upscales the 1x buffer 3x. A `grim` screenshot shows it (crisp
right after a compositor restart, soft again after one off/on cycle). Only
a scale *change* triggers a redraw, so `kinboard-kiosk-screen on` now
nudges the output to another scale and back two seconds after enabling
it; the page relayouts once and is crisp. (At `KIOSK_SCALE=1`, used since
2026-12-22, there is nothing to upscale and the nudge is skipped.) Cage 0.2 has no
`wlr-output-power-management` (so `wlopm`, which would have kept the output
enabled, is not an option). To check: `grim /tmp/s.png` on the kiosk and
zoom into text.

## Gotchas hit on 2026-09-23

- **"Aw, Snap!" (error code 5) at 13:27, found by chance at ~16:50.** Wi-Fi
  and Kinboard were healthy; the page's renderer had crashed and the only
  recovery was the 03:30 nightly restart, ~14 h away. Now handled by the
  crash watcher (see *Crash watcher, nightly restart and the stale-Chromium
  hook* in `kiosk/README.md`).
- **What the crash is.** Parse the minidump in `Crash Reports/pending/`: the
  exception is signal 5 (SIGTRAP; on Linux the "error code" on the Aw Snap
  page is the renderer's termination signal), and the crash keys include
  `discardable-memory-ipc-requested-size=4194304` and
  `discardable-memory-ipc-error-cause=browser side`. The renderer asked the
  browser process for a 4 MiB discardable shared-memory segment, got an
  invalid region back, and called `TerminateBecauseOutOfMemory` on purpose.
  The 09-07 and 09-19 dumps have the identical signature. No OOM kill
  (`oom_kill 0` in `/proc/vmstat`), no throttling, no network loss.
- **What set it off: a Kinboard realtime write storm.** Kinboard's meal-plan
  hook upserts `meal_plans` on every read and refetches on every
  `meal_plans` realtime event, so two open clients feed each other writes
  (2.4 M UPDATEs on 5 rows by that day, up to 405/s). Realtime logged
  `MessagePerSecondRateLimitReached` at 12:36, 12:43 and **13:27:06**, two
  seconds after the crash; on 09-19 it tripped 14 s before that crash.
  Storms push the kiosk to ~1.6 of its 1.8 GB (Beszel 12:40–12:50 peak 1.64
  GB, CPU 66%). Fixed on the server by a mounted local migration, later
  by upstream (1.12.1, #287); see `docs/kinboard-history.md`, *meal_plans
  realtime write storm*.
- **Still unproven:** exactly why the browser-side allocation failed. The
  Beszel peak for 13:20–13:30 is only 0.67 GB, so either the spike was
  shorter than its once-a-minute sampling, or the storm broke it some other
  way. The leading guess is `/tmp` (a 923 MB tmpfs that Chromium uses for
  shared memory here, since the RPi `/etc/chromium.d/dev-shm` snippet adds
  `--disable-dev-shm-usage`) filling up. Chromium's stderr goes to tty1, not
  the journal, so the errno was lost at the restart.
- **Beszel's 10-minute averages hide these storms.** They last a minute or
  two; look at the peak fields (`mm` memory, `cpum` CPU) in `system_stats`,
  not `mu`/`cpu`.
- **Side finding, not causal:** after the 03:31 nightly restart one core sits
  at 100% until 06:00 (Beszel CPU ~25% of 4 cores, against ~10% during the
  day), and the page's renderer only launches at 06:00:03 when the screen
  comes on. Explained and fixed on 2026-09-24:
  `docs/kiosk-overnight-cpu-spin.md`.

## Gotchas hit on 2026-09-19

- **The Wi-Fi link can die silently, and nothing notices.** At 15:15 the kiosk
  stopped passing traffic and stayed that way for 1½ h, still powered and
  rendering. Every local indicator looked healthy: `nmcli` said
  `wlan0 connected`, `iw dev wlan0 link` showed the BSSID at -57 dBm, the
  `.206` lease and default route were present, and `ip -s link` counted zero
  TX/RX errors — but `ping -I wlan0 192.168.86.1` could not even ARP the
  gateway. NetworkManager and wpa_supplicant logged **nothing**, so neither
  ever retried, and the Pi never self-healed.
  The trigger is **not known**. A failed WPA group rekey was the first
  theory and is wrong: the Nest rekeys the GTK once a day at 10:48 (seen on
  the 17th, 18th and 19th), and a bad GTK cannot break the kiosk's own
  unicast ARP to the gateway anyway. The kiosk was associated to the Nest
  router itself, not a mesh point. The only Pi-side change that day was
  unattended-upgrades restarting `wpasupplicant` (2:2.10-24+rpt1) at 06:19,
  nine hours earlier; no causal link found. Details and the open hypotheses
  in `docs/kiosk-wifi-silent-link-death.md`.
  Fix in the moment: `sudo nmcli connection down netplan-wlan0-homewifi && sudo
  nmcli connection up netplan-wlan0-homewifi` — no reboot needed. Diagnosing it
  needs the temporary Ethernet cable again, and the journal is volatile, so
  get in **before** power-cycling or the evidence is gone. SmokePing's
  `kitchen_kiosk` target on the Pi is what dates the outage:
  `docker exec con_smokeping rrdtool fetch /data/path/kitchen_kiosk.rrd AVERAGE -r 300 -s -48h`.
  Durable fix, built the same day: the **[Wi-Fi reachability
  watchdog](../kiosk/README.md#wi-fi-reachability-watchdog)** now pings the gateway every
  minute, bounces the link after 5 failed minutes and writes the evidence to
  `/var/log/kinboard-kiosk-net.log`, which survives a power cycle.
- **Chromium "Aw, Snap!" (error code 5) at 20:50, everything else healthy.**
  A renderer crash; Chromium leaves it on screen forever. Crash dumps land in
  `~kiosk/.config/chromium/Crash Reports/pending/`. Fix in the moment:
  `make kiosk-restart`. **Corrected 2026-09-23:** this was first blamed on
  the 06:18 Chromium 152→153 upgrade running under the old browser. It was
  not: `cage@tty1` had been restarted at 16:48 that afternoon, so the
  browser was already the new binary, and the dump itself says
  `ver=153.0.8010.47`. Its signature matches the 09-07 and 09-23 crashes;
  see *Gotchas hit on 2026-09-23* for the actual mechanism.
- **`/etc/hosts` edits do not survive a reboot.** The Imager's user-data sets
  cloud-init's `manage_etc_hosts: true`, so `/etc/hosts` is regenerated from
  `/etc/cloud/templates/hosts.debian.tmpl` at every boot. The `kinboard.local`
  pin added in step 3 of the rebuild was therefore wiped by the 2026-09-17 04:00
  unattended-upgrades reboot, leaving the kiosk on mDNS alone — which is why
  the screen showed `DNS_PROBE_STARTED` rather than a connection timeout once
  Wi-Fi died. Step 3 of the rebuild in `kiosk/README.md` now writes the template instead.

## Gotchas hit on 2026-09-05

- **Pi 4 would not boot the card** (ACT LED dark): the EEPROM had a USB-only
  `BOOT_ORDER` from its SSD days. Fix: boot once from an EEPROM rescue card
  (Imager → *Misc utility images* → *Bootloader (Pi 4 family)* → *SD Card
  Boot*; a 2023 one on hand worked) until the green LED blinks steadily, then
  swap the OS card back. Trixie's first boot then updated the bootloader to
  2026-05-17 by itself.
- **Wi-Fi SSID is case-sensitive, and the typo is not fixable by renaming
  alone.** The SSID was entered as `homewifi`; NetworkManager never matched
  `HomeWiFi`. Imager stores the passphrase as a 64-hex PSK derived from
  *passphrase + SSID*, so after `nmcli con modify netplan-wlan0-homewifi
  802-11-wireless.ssid HomeWiFi` the handshake still failed (`WRONG_KEY`). The
  passphrase had to be re-entered:
  `read -rsp 'HomeWiFi password: ' P; echo; sudo nmcli con modify netplan-wlan0-homewifi wifi-sec.psk "$P"`
  (keeps it out of history). Diagnosing this needed a temporary Ethernet
  cable; the kiosk is Wi-Fi only in normal use.
- **Stale host key.** The desktop's `known_hosts` still holds the old
  `dockerhost` key for `192.168.86.197`, which the wired MAC still leases.
  Connect by name, or use `-o HostKeyAlias=kitchen-kiosk.local` by IP.
- The SD card was not blank (an old Bookworm staging image from the Pi 5's
  first setup); mount read-only and look before flashing any reused card.
