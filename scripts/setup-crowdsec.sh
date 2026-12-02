#!/bin/sh
# One-time host setup: the CrowdSec firewall bouncer, which turns CrowdSec's decisions into nftables drops.
# Runs on the host (not Docker) because it edits the firewall. Coexists with ufw (separate nft table).
# Also registers the web UI (crowdsec-web-ui) with CrowdSec.
# Safe to re-run. Usage on the Pi, after start.sh brought up /srv/crowdsec: sudo sh setup-crowdsec.sh
set -e
CONF=/etc/crowdsec/bouncers/crowdsec-firewall-bouncer.yaml

i=0
until docker exec crowdsec cscli lapi status >/dev/null 2>&1; do
  i=$((i + 1)); [ "$i" -lt 30 ] || { echo "crowdsec container not ready" >&2; exit 1; }
  sleep 2
done

# Debian's package; no-recommends so it doesn't pull a second, native crowdsec.
apt-get install -y --no-install-recommends crowdsec-firewall-bouncer nftables

docker exec crowdsec cscli bouncers delete host-firewall >/dev/null 2>&1 || true
KEY=$(docker exec crowdsec cscli bouncers add host-firewall -o raw)

sed -i -e 's|^mode:.*|mode: nftables|' \
       -e 's|^api_url:.*|api_url: http://127.0.0.1:8090/|' \
       -e "s|^api_key:.*|api_key: $KEY|" "$CONF"

# Web UI: register it as a watcher machine (-f /dev/null keeps the container's own credentials file).
ENV=$(dirname "$0")/../crowdsec/.env
sed -i '/^WEBUI_LAPI_PASSWORD=$/d' "$ENV"   # an empty placeholder would otherwise block generation
grep -q '^WEBUI_LAPI_PASSWORD=.' "$ENV" || echo "WEBUI_LAPI_PASSWORD=$(tr -dc a-f0-9 </dev/urandom | head -c 64)" >> "$ENV"
PW=$(sed -n 's/^WEBUI_LAPI_PASSWORD=//p' "$ENV")
docker exec crowdsec cscli machines add crowdsec-web-ui --password "$PW" -f /dev/null --force
docker compose -f "$(dirname "$0")/../crowdsec/compose.yml" up -d crowdsec-web-ui   # picks up the password

systemctl enable crowdsec-firewall-bouncer
systemctl restart crowdsec-firewall-bouncer
sleep 3
docker exec crowdsec cscli bouncers list   # expect host-firewall with a recent "Last API pull"
