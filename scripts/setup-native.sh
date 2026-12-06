#!/bin/sh
# One-time host setup: put the native web UIs (Cockpit, Pi-hole) behind Caddy + SSO only.
# Bind them to localhost so the LAN can't bypass TLS/login via 192.168.2.7:<port>.
# Safe to re-run. Usage on the Pi: sudo sh setup-native.sh
set -e

# Cockpit: listen on localhost only.
mkdir -p /etc/systemd/system/cockpit.socket.d
printf '[Socket]\nListenStream=\nListenStream=127.0.0.1:9090\n' \
  > /etc/systemd/system/cockpit.socket.d/listen.conf

# Cockpit: trust the browser origins Caddy serves (enforced, not disabled) and
# Caddy's X-Forwarded-Proto, so Cockpit knows the browser is on HTTPS.
[ -f /etc/cockpit/cockpit.conf ] && cp /etc/cockpit/cockpit.conf /etc/cockpit/cockpit.conf.bak
cat > /etc/cockpit/cockpit.conf <<'EOF'
[WebService]
Origins = https://cockpit.nikmen.duckdns.org:8443 https://cockpit.nikmen.duckdns.org
ProtocolHeader = X-Forwarded-Proto
EOF

# Pi-hole web UI: localhost only (DNS/DHCP on the LAN are unaffected).
pihole-FTL --config webserver.port '127.0.0.1:8081'

systemctl daemon-reload
systemctl restart cockpit.socket pihole-FTL
echo "listening (expect 127.0.0.1 only for 8081/9090):"
ss -tlnp | grep -E ':(8081|9090)\b'

# Firewall: inbound only what the house and Caddy need. Covers IPv6 too.
# Docker-published ports bypass ufw, which is why compose ports stay on 127.0.0.1.
command -v ufw >/dev/null || apt-get install -y ufw
ufw default deny incoming
ufw default allow outgoing
ufw allow from 192.168.2.0/24 to any port 22 proto tcp   # SSH, LAN only
ufw allow from 192.168.2.0/24 to any port 53             # DNS (Pi-hole), LAN only
ufw allow from 192.168.2.0/24 to any port 22000         # Syncthing direct sync, LAN only (away = relays)
ufw allow from 192.168.2.0/24 to any port 21027 proto udp   # Syncthing LAN discovery
ufw allow 67/udp                                        # DHCP: clients ask from 0.0.0.0
ufw allow from 192.168.2.0/24 to any port 80 proto tcp   # Caddy http→https redirect
ufw allow 443/tcp                                        # Caddy (router maps public 8443 → 443)
ufw allow 8443/tcp                                       # Caddy, same URL at home
ufw allow 9443/tcp                                       # Caddy layer4 → pwvault board (raw TLS, mTLS on the board)
ufw delete allow from 172.16.0.0/12 >/dev/null 2>&1 || true   # old rule: containers could reach every host port
ufw allow from 172.16.0.0/12 to any port 53              # Docker containers → host DNS (Pi-hole) only
ufw --force enable
ufw status verbose
