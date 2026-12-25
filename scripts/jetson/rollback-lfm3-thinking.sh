#!/usr/bin/env bash

# Ensure running as root
if [ $(id -u) -ne 0 ]; then
  echo 'Run with sudo' >&2
  exit 1
fi

BACKUP=/home/wael/fleet-backup/fleet-routing-lfm3.service.pre-thinking-off.bak
UNIT=/etc/systemd/system/fleet-routing-lfm3.service

# Verify backup exists
if [ ! -f "$BACKUP" ]; then
  echo 'Backup file missing: $BACKUP' >&2
  exit 1
fi

# Restore backup
cp "$BACKUP" "$UNIT"
chmod 644 "$UNIT"
systemctl daemon-reload && systemctl restart fleet-routing-lfm3.service

# Wait for health endpoint
for i in {1..60}; do
  status=$(curl -s -o /dev/null -w "%{http_code}" http://127.0.0.1:18010/health)
  if [ "$status" -eq 200 ]; then
    break
  fi
  sleep 1
done

exit 0
