# Installation paths (override with e.g. `make PREFIX=/opt install` or `make DESTDIR=/tmp/stage install`)
DESTDIR       ?=
PREFIX        ?= /usr/local
BINDIR        ?= $(PREFIX)/bin
SYSTEMD_DIR   ?= /etc/systemd/system
ENV_DIR       ?= /etc/test-monitor
LOGROTATE_DIR ?= /etc/logrotate.d
STATE_DIR     ?= /var/lib/test-monitor
LOG_FILE      ?= /var/log/monitoring.log
LOCK_DIR      ?= /run/lock

SERVICE_NAME  := test-monitor
SERVICE_FILE  := $(SERVICE_NAME).service
TIMER_FILE    := $(SERVICE_NAME).timer
ENV_FILE_NAME := $(SERVICE_NAME).env
LOGROTATE_CFG := $(SERVICE_NAME)

INSTALL_BIN   := $(BINDIR)/$(SERVICE_NAME).sh
STAGE_BIN     := $(DESTDIR)$(INSTALL_BIN)
STAGE_SVC     := $(DESTDIR)$(SYSTEMD_DIR)/$(SERVICE_FILE)
STAGE_TMR     := $(DESTDIR)$(SYSTEMD_DIR)/$(TIMER_FILE)
STAGE_ENV     := $(DESTDIR)$(ENV_DIR)/$(ENV_FILE_NAME)
STAGE_LR      := $(DESTDIR)$(LOGROTATE_DIR)/$(LOGROTATE_CFG)
STAGE_STATE   := $(DESTDIR)$(STATE_DIR)
STAGE_LOG     := $(DESTDIR)$(LOG_FILE)
STAGE_LOCK    := $(DESTDIR)$(LOCK_DIR)

.PHONY: all install uninstall enable disable start stop status logs test lint

all:
	@echo "Targets: install | uninstall | enable | disable | start | stop | status | logs | test | lint"

install:
	@echo "Installing..."
	install -d "$(DESTDIR)$(BINDIR)" "$(DESTDIR)$(SYSTEMD_DIR)" "$(DESTDIR)$(ENV_DIR)" "$(DESTDIR)$(LOGROTATE_DIR)" "$(STAGE_STATE)" "$(STAGE_LOCK)" "$(dir $(STAGE_LOG))"
	install -m 0755 bin/$(SERVICE_NAME).sh "$(STAGE_BIN)"
	sed "s|^ExecStart=.*|ExecStart=$(INSTALL_BIN)|" systemd/$(SERVICE_FILE) > "$(STAGE_SVC)"
	chmod 0644 "$(STAGE_SVC)"
	install -m 0644 systemd/$(TIMER_FILE) "$(STAGE_TMR)"
	@if [ ! -f "$(STAGE_ENV)" ]; then install -m 0644 systemd/$(ENV_FILE_NAME) "$(STAGE_ENV)"; else echo "Keep existing $(STAGE_ENV)"; fi
	install -m 0644 logrotate/$(LOGROTATE_CFG) "$(STAGE_LR)"
	touch "$(STAGE_LOG)"
	chmod 0644 "$(STAGE_LOG)"
	@if [ -z "$(DESTDIR)" ]; then \
		systemctl daemon-reload; \
		systemctl enable --now $(TIMER_FILE); \
		echo "Installed. See: make status | make logs"; \
	else \
		echo "Staged install under $(DESTDIR) (systemctl skipped)."; \
	fi

uninstall:
	@echo "Uninstalling..."
	@if [ -z "$(DESTDIR)" ]; then \
		systemctl disable --now $(TIMER_FILE) 2>/dev/null || true; \
		systemctl stop $(SERVICE_FILE) 2>/dev/null || true; \
	fi
	rm -f "$(STAGE_SVC)" "$(STAGE_TMR)" "$(STAGE_BIN)" "$(STAGE_LR)"
	@if [ -z "$(DESTDIR)" ]; then systemctl daemon-reload; fi
	@echo "NOTE: $(STAGE_ENV), $(STAGE_STATE), and $(STAGE_LOG) were kept; remove manually if desired."

enable:
	systemctl enable --now $(TIMER_FILE)

disable:
	systemctl disable --now $(TIMER_FILE)

start:
	systemctl start $(SERVICE_FILE)

stop:
	systemctl stop $(SERVICE_FILE)

status:
	systemctl status --no-pager $(SERVICE_FILE) || true
	systemctl status --no-pager $(TIMER_FILE) || true

logs:
	journalctl -u $(SERVICE_FILE) -n 100 --no-pager || true
	@echo "tail of $(LOG_FILE):"
	@- tail -n 50 "$(LOG_FILE)" || true

test:
	bash tests/test_monitor.sh

lint:
	bash -n bin/$(SERVICE_NAME).sh tests/test_monitor.sh
	@if command -v shellcheck >/dev/null 2>&1; then \
		shellcheck -x bin/$(SERVICE_NAME).sh tests/test_monitor.sh; \
	else \
		echo "shellcheck not installed (skip)"; \
	fi
