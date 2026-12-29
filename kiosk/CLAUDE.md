# kiosk/

Files deployed to `kitchen-kiosk`, the Pi 4 behind the kitchen wall display. The host keeps
no clone of this repo. `kiosk/README.md` is the build record and the reference for every
script and knob; read the section for the part you are changing. Past failures are in
`docs/kiosk-history.md`.

- **Edit here, then `make kiosk-install` from a dev clone.** Do not edit the installed copies
  on the kiosk: the next install overwrites them. `R=1` also restarts the display, which a
  changed wrapper, zoom script, screen script or its units, `cage@.service` or Chromium
  policy needs.
- **`/etc/default/kinboard-kiosk` is the exception.** It holds the live settings and the
  installer keeps it. Document a new setting in `kinboard-kiosk.defaults.example`; an
  existing kiosk gets it only if `install.sh` appends it. That code cuts blocks out of the
  example file by their header comments, and the crash block runs to the end of the file. A
  new block at the end therefore needs its own append step and an end marker for the crash one.
- **A new file must be added to `install.sh` in three places:** the existence check, the
  `scp` list and the `sudo install` lines. Units also need an `enable` line. Shell scripts
  also go in the `sh -n` line there and the `shellcheck` line in `.githooks/pre-commit`.
  Then add the file to the table in `kiosk/README.md`.
- **`KIOSK_MODE`, `KIOSK_SCALE` and `KIOSK_ZOOM` change together.** See *1080p and page zoom*
  in `kiosk/README.md`.
- **Chromium must not start while the output is off.** It busy-loops and holds a core until
  the screen comes on (`docs/kiosk-overnight-cpu-spin.md`). The wrapper waits for the output;
  keep that wait.
- **The Wi-Fi watchdog tests reachability, not link state.** In the 2026-09-19 outage every
  link indicator looked healthy while no traffic passed
  (`docs/kiosk-wifi-silent-link-death.md`).
- **Collect evidence before rebooting the kiosk.** Its journal is in RAM. The logs that
  survive are `/var/log/kinboard-kiosk-net.log` and `/var/log/kinboard-kiosk-crash.log`
  (`make kiosk-net-log`, `make kiosk-crash-log`).
- **Never reattach the SSD labelled "dockerhost rollback".** It is the shelved copy of the old
  server, and this Pi would boot it.

Access: `ssh kiosk@kitchen-kiosk.local` (key only, passwordless sudo).
