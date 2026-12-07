#!/bin/sh
# Bring up everything: native services (systemd) + all compose services. Safe to re-run.
# Usage on the Pi: sudo /srv/scripts/start.sh
set -e

# Pi-hole first: it's the house DHCP/DNS and must not wait on Docker.
systemctl enable --now pihole-FTL cockpit.socket docker

# One compose project per folder (what Dockge manages). One broken folder doesn't stop the rest.
for f in /srv/*/compose.yml /srv/*/compose.yaml; do
  [ -f "$f" ] || continue
  grep -q '^x-autostart: false' "$f" && continue   # on/off stacks (camera/): Dockge only
  docker compose -f "$f" up -d --build --remove-orphans || echo "FAILED: $f" >&2
done

# Caddyfile is a bind mount: an edit doesn't recreate the container, so tell Caddy to re-read it.
docker exec caddy caddy reload --config /etc/caddy/Caddyfile || echo "FAILED: caddy reload" >&2

docker ps --format 'table {{.Names}}\t{{.Status}}'
systemctl is-active pihole-FTL cockpit.socket
