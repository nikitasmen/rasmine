#!/bin/sh
# One-time host setup: the CrowdSec firewall bouncer, which turns CrowdSec's decisions into nftables drops.
# Runs on the host (not Docker) because it edits the firewall. Coexists with ufw (separate nft table).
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

systemctl enable crowdsec-firewall-bouncer
systemctl restart crowdsec-firewall-bouncer
sleep 3
docker exec crowdsec cscli bouncers list   # expect host-firewall with a recent "Last API pull"
