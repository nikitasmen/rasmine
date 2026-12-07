#!/bin/sh
# One-time host setup: send every container's logs to journald, so Cockpit → Logs
# shows Docker apps next to Pi-hole, Cockpit, ssh, ufw... in one place, searchable.
# `docker logs` / Dockge's Logs keep working. Safe to re-run. Usage on the Pi: sudo sh setup-logs.sh
set -e

# Merge into daemon.json (it holds data-root=/srv/docker; never overwrite it).
# tag={{.Name}}: Cockpit's "Identifier" filter shows the container name, not its ID.
[ -f /etc/docker/daemon.json ] && cp /etc/docker/daemon.json /etc/docker/daemon.json.bak
python3 - <<'EOF'
import json, os
p = "/etc/docker/daemon.json"
c = json.load(open(p)) if os.path.exists(p) else {}
c["log-driver"] = "journald"
c["log-opts"] = {"tag": "{{.Name}}"}
json.dump(c, open(p, "w"), indent=2)
print(json.dumps(c, indent=2))
EOF

# Cap the journal so it can't fill the SD card (journald only persists if /var/log/journal exists).
mkdir -p /etc/systemd/journald.conf.d
printf '[Journal]\nSystemMaxUse=500M\n' > /etc/systemd/journald.conf.d/size.conf
systemctl restart systemd-journald

systemctl restart docker
# Containers keep their old log driver until recreated (a restart isn't enough).
for f in /srv/*/compose.yml /srv/*/compose.yaml; do
  [ -f "$f" ] || continue
  grep -q '^x-autostart: false' "$f" && continue   # on/off stacks (camera/): recreate from Dockge when next used
  docker compose -f "$f" up -d --force-recreate || echo "FAILED: $f" >&2
done
echo "OK: logs in Cockpit → Logs (Identifier = container name), or: journalctl -f CONTAINER_NAME=caddy"
