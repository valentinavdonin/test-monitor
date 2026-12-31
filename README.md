# test-monitor

Lightweight Linux process monitor (`bash` + `systemd` oneshot/timer + `logrotate`).
Русская версия: [README.ru.md](README.ru.md).

[![CI](https://github.com/valentinavdonin/test-monitor/actions/workflows/ci.yml/badge.svg)](https://github.com/valentinavdonin/test-monitor/actions/workflows/ci.yml)

## What it does

Every minute (`systemd` timer with `Persistent=true`), `test-monitor.sh`:

1. Checks whether an exact process name (`PROC_NAME`, default `test`) is running via `pgrep -xo`.
2. If running, reads `starttime` (field 22 of `/proc/<pid>/stat`, parsed safely after the last `) ` so spaces/parentheses in `comm` do not shift columns) and `/proc/sys/kernel/random/boot_id`.
3. Logs a restart to `/var/log/monitoring.log` if `boot_id` matches the previous run and `starttime` changed.
4. Atomically updates state in `/var/lib/test-monitor/state` (`mktemp` + `mv`).
5. Sends an HTTPS ping to `MONITOR_URL` and logs the real `curl` exit code on failure.

If the process is not running, it exits silently without hitting the endpoint.

## Install

Requires Linux with `systemd`, `curl`, `flock`, `pgrep`, and root privileges.

```bash
git clone https://github.com/valentinavdonin/test-monitor.git
cd test-monitor
sudo make install
```

Default paths:
- Script: `/usr/local/bin/test-monitor.sh`
- Units: `/etc/systemd/system/test-monitor.service`, `/etc/systemd/system/test-monitor.timer`
- Config: `/etc/test-monitor/test-monitor.env`
- State: `/var/lib/test-monitor/state`
- Log: `/var/log/monitoring.log`
- Logrotate: `/etc/logrotate.d/test-monitor`

`PREFIX` and `DESTDIR` are supported; `make install` updates `ExecStart=` in the installed service unit to match `PREFIX`:

```bash
sudo make PREFIX=/opt/test-monitor install
```

## Configure

Edit `/etc/test-monitor/test-monitor.env`:

```bash
PROC_NAME=test
MONITOR_URL=https://test.com/monitoring/test/api
# CURL_CONNECT_TIMEOUT=5
# CURL_MAX_TIME=10
# STATE_DIR=/var/lib/test-monitor
# LOG_FILE=/var/log/monitoring.log
# LOCK_FILE=/run/lock/test-monitor.lock
```

## Verify & Test

Run unit/integration tests locally (no root required):

```bash
make lint
make test
```

Check systemd state on a target host:

```bash
make status
make logs
```

## License

MIT — see [LICENSE](LICENSE).
