# test-monitor

Лёгкий мониторинг Linux-процесса (`bash` + `systemd` oneshot/timer + `logrotate`).
English version: [README.md](README.md).

[![CI](https://github.com/valentinavdonin/test-monitor/actions/workflows/ci.yml/badge.svg)](https://github.com/valentinavdonin/test-monitor/actions/workflows/ci.yml)

## Как работает

Раз в минуту (`systemd`-таймер, `Persistent=true`) скрипт `test-monitor.sh`:

1. Проверяет, запущен ли процесс с точным именем `PROC_NAME` (по умолчанию `test`) через `pgrep -xo`.
2. Если процесс работает, читает `starttime` (22-е поле `/proc/<pid>/stat`, безопасно отсекая `comm` до последнего `) `, чтобы пробелы и скобки в имени не сдвигали поля) и `boot_id`.
3. При совпадении `boot_id` и изменении `starttime` пишет событие перезапуска в `/var/log/monitoring.log`.
4. Атомарно обновляет состояние в `/var/lib/test-monitor/state` (`mktemp` + `mv`).
5. Отправляет HTTPS-запрос на `MONITOR_URL`; при ошибке пишет в лог реальный код выхода `curl`.

Если процесс не запущен — тихо завершается без запроса к серверу мониторинга.

## Установка

Требуется Linux с `systemd`, `curl`, `flock`, `pgrep` и правами `root`.

```bash
git clone https://github.com/valentinavdonin/test-monitor.git
cd test-monitor
sudo make install
```

При установке с кастомным `PREFIX` путь в `ExecStart=` юнита подставляется автоматически:

```bash
sudo make PREFIX=/opt/test-monitor install
```

Поддерживается и `DESTDIR` для сборки пакетов/стейджинга (вызов `systemctl` при этом пропускается).

## Настройка

Файл `/etc/test-monitor/test-monitor.env`:

```bash
PROC_NAME=test
MONITOR_URL=https://test.com/monitoring/test/api
# CURL_CONNECT_TIMEOUT=5
# CURL_MAX_TIME=10
# STATE_DIR=/var/lib/test-monitor
# LOG_FILE=/var/log/monitoring.log
# LOCK_FILE=/run/lock/test-monitor.lock
```

## Проверка и тесты

Локальные автотесты (без `root` и без реального `systemd`):

```bash
make lint
make test
```

Проверка на сервере:

```bash
make status
make logs
```

## Лицензия

MIT — см. [LICENSE](LICENSE).
