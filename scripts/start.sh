#!/bin/sh
# Bring up everything: native services (systemd) + all compose services. Safe to re-run.
# Usage on the Pi: sudo /srv/scripts/start.sh
set -e

# Pi-hole first: it's the house DHCP/DNS and must not wait on Docker.
systemctl enable --now pihole-FTL cockpit.socket docker

cd /srv
docker compose up -d --build --remove-orphans

docker compose ps --format 'table {{.Name}}\t{{.Status}}'
systemctl is-active pihole-FTL cockpit.socket
