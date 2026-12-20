# Common operations for the home dockerhost. Run from the repo root on the Pi.
# Backup/restore runbook: docs/backup-restore.md
# `make` or `make help` lists targets.

COMPOSE := docker compose
BACKUP_KEEP_DAYS ?= 30
# Kinboard is a separate compose project driven by upstream's start.sh (kinboard/README.md).
KINBOARD_DIR := kinboard/upstream/webapp/docker
# The wall dashboard Pi (kiosk/README.md); reached over ssh, holds no clone of this repo.
KIOSK_HOST ?= kiosk@kitchen-kiosk.local

.DEFAULT_GOAL := help
.PHONY: help up down restart pull update ps logs caddy-reload \
        smokeping-targets beszel-key ha-init ha-check \
        mdns-install mdns-restart mdns-status \
        backup-db backup-cloud backup-list backup-prune backup-install backup-status \
        restore-test restore-test-clean dev-setup \
        kinboard-up kinboard-status kinboard-logs \
        kiosk-install kiosk-restart kiosk-status kiosk-logs kiosk-screen kiosk-net kiosk-net-log kiosk-crash-log kiosk-beszel-install

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | \
		awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-14s\033[0m %s\n", $$1, $$2}'

up: ## Start / refresh the whole stack
	$(COMPOSE) up -d

down: ## Stop and remove the stack (and any orphaned containers)
	$(COMPOSE) down --remove-orphans

restart: ## Restart all services
	$(COMPOSE) restart

pull: ## Pull newer images
	$(COMPOSE) pull

update: pull up ## Pull newer images and apply them

ps: ## Show service status
	$(COMPOSE) ps

logs: ## Follow logs (all, or one service: make logs S=caddy)
	$(COMPOSE) logs -f $(S)

caddy-reload: ## Reload Caddy after editing caddy/Caddyfile (no downtime)
	$(COMPOSE) exec caddy caddy reload --config /etc/caddy/Caddyfile

smokeping-targets: ## Apply tracked smokeping/Targets to the prober and restart it
	@test -d smokeping/config || { echo "smokeping/config not found - run 'make up' first so SmokePing creates it"; exit 1; }
	cp smokeping/Targets smokeping/config/Targets
	$(COMPOSE) restart smokeping
	@echo "Applied smokeping/Targets and restarted SmokePing"

beszel-key: ## Print the Beszel hub's public key (paste into env.d/beszel.env as KEY=)
	@test -f beszel/data/id_ed25519 || { echo "beszel/data/id_ed25519 not found - run 'make up' first so the hub generates its key"; exit 1; }
	@sudo ssh-keygen -y -f beszel/data/id_ed25519

ha-init: ## Create Home Assistant's gitignored include files (once, before the first make up)
	@mkdir -p homeassistant/themes
	@test -f homeassistant/automations.yaml || echo '[]' > homeassistant/automations.yaml
	@touch homeassistant/scripts.yaml homeassistant/scenes.yaml
	@echo "homeassistant/ ready; now make up"

ha-check: ## Validate homeassistant/configuration.yaml (run before restarting HA after an edit)
	$(COMPOSE) exec homeassistant python -m homeassistant --script check_config -c /config

mdns-install: ## Install + enable the mDNS alias service (one-time, sudo)
	sed 's|^ExecStart=.*|ExecStart=$(CURDIR)/mdns-aliases/mdns-aliases.sh|' \
		mdns-aliases/mdns-aliases.service \
		| sudo tee /etc/systemd/system/mdns-aliases.service >/dev/null
	sudo systemctl daemon-reload
	sudo systemctl enable --now mdns-aliases.service

mdns-restart: ## Restart the mDNS alias service (after editing mdns-aliases/aliases)
	sudo systemctl restart mdns-aliases.service

mdns-status: ## Show mDNS alias service status
	systemctl status mdns-aliases.service --no-pager

backup-db: ## Dump the recipes Postgres DB into backups/ (local only)
	@./scripts/db-backup.sh

backup-cloud: ## Dump + upload to the cloud remote (what the nightly timer runs)
	@./scripts/db-backup.sh --upload

backup-list: ## List the DB dumps held on the cloud remote
	@./scripts/db-restore.sh --list

backup-prune: ## Delete local DB backups older than BACKUP_KEEP_DAYS (default 30)
	@find backups -maxdepth 1 \( -name 'recipes-*.dump' -o -name 'recipes-*.sql' -o -name 'kinboard-*.dump' \) -type f -mtime +$(BACKUP_KEEP_DAYS) -print -delete 2>/dev/null || true
	@echo "Pruned local backups older than $(BACKUP_KEEP_DAYS) days"

backup-install: ## Install + enable the nightly cloud-backup systemd timer (one-time, sudo)
	sed -e 's|^User=.*|User=$(shell id -un)|' \
	    -e 's|^WorkingDirectory=.*|WorkingDirectory=$(CURDIR)|' \
	    -e 's|^ExecStart=.*|ExecStart=$(CURDIR)/scripts/db-backup.sh --upload|' \
	    cloud-backup/cloud-backup.service \
	    | sudo tee /etc/systemd/system/cloud-backup.service >/dev/null
	sudo cp cloud-backup/cloud-backup.timer /etc/systemd/system/cloud-backup.timer
	sudo systemctl daemon-reload
	sudo systemctl enable --now cloud-backup.timer
	systemctl list-timers cloud-backup.timer --no-pager

backup-status: ## Show the backup timer's next run and the last run's log
	@systemctl list-timers cloud-backup.timer --no-pager
	@journalctl -u cloud-backup.service -n 30 --no-pager

restore-test: ## Fetch the newest cloud dump and restore it into a throwaway DB container (F=file or N=name to pick one)
	@if [ -n "$(F)" ]; then ./scripts/db-restore.sh "$(F)"; else ./scripts/db-restore.sh --from-cloud $(N); fi

restore-test-clean: ## Remove the throwaway restore-test DB container
	docker rm -f con_db_restoretest

kinboard-up: ## Start / refresh the Kinboard stack (upstream start.sh up)
	@test -f $(KINBOARD_DIR)/.env || { echo "$(KINBOARD_DIR)/.env not found - see kinboard/README.md (git submodule update --init; setup.sh)"; exit 1; }
	cd $(KINBOARD_DIR) && ./start.sh up

kinboard-status: ## Show Kinboard container state
	cd $(KINBOARD_DIR) && ./start.sh status

kinboard-logs: ## Follow Kinboard logs (all, or one service: make kinboard-logs S=webapp)
	cd $(KINBOARD_DIR) && ./start.sh logs $(S)

kiosk-install: ## Deploy kiosk/ (wrapper, screen schedule, Wi-Fi watchdog, nightly restart, crash watcher, cage@.service, PAM) to $(KIOSK_HOST) and enable cage@tty1 (R=1 to restart it too)
	@KIOSK_HOST=$(KIOSK_HOST) ./kiosk/install.sh $(if $(R),--restart,)

kiosk-restart: ## Restart the kiosk compositor (after editing /etc/default/kinboard-kiosk on the kiosk)
	ssh -o BatchMode=yes $(KIOSK_HOST) sudo systemctl restart cage@tty1.service

kiosk-status: ## Show the kiosk unit state and logind sessions
	@ssh -o BatchMode=yes $(KIOSK_HOST) 'systemctl status cage@tty1.service --no-pager; echo; loginctl'

kiosk-logs: ## Follow the kiosk compositor + Chromium journal
	ssh -o BatchMode=yes $(KIOSK_HOST) journalctl -u cage@tty1.service -f

kiosk-screen: ## Kiosk display: S=status (default) | off | on | auto (re-apply the KIOSK_SCREEN_OFF/ON schedule)
	@ssh -o BatchMode=yes $(KIOSK_HOST) 'env WAYLAND_DISPLAY=wayland-0 XDG_RUNTIME_DIR=/run/user/1000 kinboard-kiosk-screen $(or $(S),status)'

kiosk-net: ## Kiosk Wi-Fi watchdog: S=status (default) | check | capture
	@ssh -o BatchMode=yes $(KIOSK_HOST) sudo -n kinboard-kiosk-net $(or $(S),status)

kiosk-net-log: ## Tail the kiosk Wi-Fi watchdog evidence log (N=lines, default 80)
	@ssh -o BatchMode=yes $(KIOSK_HOST) sudo -n tail -n $(or $(N),80) /var/log/kinboard-kiosk-net.log

kiosk-crash-log: ## Chromium crash auto-restarts on the kiosk, plus the crash dumps on disk
	@ssh -o BatchMode=yes $(KIOSK_HOST) 'sudo -n tail -n 20 /var/log/kinboard-kiosk-crash.log; echo "--- dumps ---"; ls -lt --time-style=+%F_%T ~/.config/chromium/"Crash Reports"/pending/*.dmp 2>/dev/null'

kiosk-beszel-install: ## Install the pinned Beszel agent .deb on $(KIOSK_HOST) (hub KEY read from dockerhost); then Add System in the hub UI
	@KIOSK_HOST=$(KIOSK_HOST) ./kiosk/install-beszel-agent.sh

dev-setup: ## Set up a dev clone: enable pre-commit hooks + check tooling (one-time)
	@./scripts/dev-setup.sh
