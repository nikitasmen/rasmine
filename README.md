# Homelab (Raspberry Pi · 192.168.2.7)

Self-hosted services behind Caddy + Google SSO, reachable at
`https://<name>.nikmen.duckdns.org:8443` — the same URL at home and away.

## How a request flows

```
browser ──► https://files.nikmen.duckdns.org:8443
   │
   ├─ DNS ── at home: Pi-hole wildcard  *.nikmen.duckdns.org → 192.168.2.7
   │         outside: DuckDNS           *.nikmen.duckdns.org → public IP
   │
   ├─ outside only: router port mapping TCP 8443 → Pi :443
   │
   ▼
Caddy (host network, :443 + :8443, wildcard TLS via DuckDNS DNS challenge)
   │
   ├─ forward_auth ──► oauth2-proxy :4180 ── not logged in? → Google login
   │                   (only emails in oauth2/emails.txt are allowed)
   ▼
service on localhost:<port>
```

Login happens once at `auth.nikmen.duckdns.org:8443`; the cookie is shared
across all subdomains.

## What runs where

| Name    | URL subdomain | Runs as            | Port  | Config                |
|---------|---------------|--------------------|-------|-----------------------|
| Caddy   | —             | Docker (host net)  | 443, 8443 | `caddy/`          |
| SSO     | `auth`        | Docker             | 4180  | `oauth2/`             |
| Files   | `files`       | Docker             | 8080  | `filebrowser/`        |
| Home    | `home`        | homepage           | 3000  | `homepage/config/`    |
| Pi-hole | `pihole`      | native (DNS + DHCP)| 8081  | Pi-hole web UI        |
| Cockpit | `cockpit`     | native             | 9090  | `/etc/cockpit/`       |
| Portainer | `docker`    | Docker             | 9000  | `portainer/`          |

Pi-hole and Cockpit are native on purpose: Cockpit manages the host itself,
and Pi-hole runs DHCP/DNS for the whole house — it must not depend on Docker.
Their web UIs are bound to `127.0.0.1` like everything else, so the LAN can't
skip TLS + SSO via `192.168.2.7:<port>`: `sudo sh scripts/setup-native.sh`.
The same script enables `ufw`: inbound only SSH/DNS/:80 from the LAN, DHCP,
and Caddy on 443/8443. Opening a new port means a `ufw allow` line there.

## Layout

```
/srv/
├── compose.yml          # only an include: list — one line per service
├── caddy/               # compose.yml, Dockerfile (Caddy + duckdns plugin), Caddyfile, data/ (certs), .env
├── oauth2/              # compose.yml, .env (Google client + cookie secret), emails.txt
├── filebrowser/         # compose.yml, data/ (db + config)
├── homepage/            # compose.yml, config/ (dashboard yaml + custom.css), .env (widget secrets)
└── files/               # the actual files served by File Browser
```

Not in git (see `.gitignore`): every `.env`, `oauth2/emails.txt`,
`caddy/data/`, `filebrowser/data/`, `files/`.

## Add a service

1. `mkdir /srv/<name>` and write `/srv/<name>/compose.yml`.
   **Bind ports to localhost** (`127.0.0.1:<port>:<port>`) — otherwise anyone
   on the Wi-Fi can reach it directly and skip the SSO.
2. Add `- <name>/compose.yml` to `/srv/compose.yml`.
3. Add `import svc <name> <port>` to `caddy/Caddyfile`
   (for anything special — static files, redirects — write a `@<name>` block instead).
4. Apply:
   ```bash
   cd /srv && docker compose up -d
   docker exec caddy caddy reload --config /etc/caddy/Caddyfile
   git add -A && git commit -m "add <name>"
   ```

No DNS, router or Google changes needed — the wildcard DNS and the single
`auth` callback cover new subdomains automatically.

**Native apps** (mobile/desktop clients) can't pass a Google login page.
For those, either keep the service home-only or bypass SSO for that host and
rely on the app's own login.

## Everyday commands

```bash
cd /srv
docker compose ps                         # status
docker compose logs -f <service>          # logs
docker compose up -d <service>            # (re)start one service after editing it
docker compose pull && docker compose up -d --build   # update all images
docker exec caddy caddy validate --config /etc/caddy/Caddyfile   # check before reload
docker exec caddy caddy reload   --config /etc/caddy/Caddyfile   # apply Caddyfile, no downtime
```

## Access control

- Allowed users: one email per line in `oauth2/emails.txt`, then
  `docker compose up -d --force-recreate oauth2-proxy`.
- Never add `--email-domain=*` to oauth2-proxy — that admits any Google account.
- Secrets live in `oauth2/.env`, `caddy/.env` and `homepage/.env` (`chmod 600`).
  `homepage/.env` holds `HOMEPAGE_VAR_PIHOLE_KEY` (Pi-hole app password) and
  `HOMEPAGE_VAR_KUMA_SLUG` (slug of an Uptime Kuma status page). After editing a
  `.env`, recreate the container (`up -d --force-recreate <svc>`); a restart
  does not reread it.

## Storage

- `/srv` is the USB HDD (`/dev/sda1`), mounted via `/etc/fstab` with `nofail`
  so the Pi still boots (and Pi-hole still serves DHCP/DNS) if the disk dies.
- Docker's data-root is `/srv/docker`; a drop-in
  (`docker.service.d/wait-for-srv.conf`, `RequiresMountsFor=/srv`) makes
  Docker wait for the disk instead of failing.
- The empty `/srv` mount point on the SD card is immutable, so nothing can
  write there while the disk is unmounted.
- Set up both with `sudo sh scripts/setup-mount.sh` (safe to re-run).
- After a power cut, if Docker fails with `mkdir /srv/docker: operation not
  permitted`, the disk isn't mounted: `sudo mount -a`, then
  `sudo scripts/start.sh`.

## Network facts worth remembering

- **The Pi is the DHCP and DNS server.** If it's down, new devices get no
  address and nothing resolves. Emergency: router → Ρυθμίσεις → LAN →
  turn *Διακομιστής DHCP* back on.
- Wildcard DNS is the Pi-hole setting `misc.dnsmasq_lines =
  address=/nikmen.duckdns.org/192.168.2.7` (set via `pihole-FTL --config`,
  the web UI refuses it).
- Router is a Vodafone H300s: ports 80/443 are reserved by Vodafone, hence 8443.
  The router's own admin page is still exposed on the public IP
  (HTTP WAN locked to "allowed") — only Vodafone (13830) can disable it.
- Caddy runs with `network_mode: host`, so it reaches services at `127.0.0.1`.
- The NixOS desktop has `192.168.2.7` hardcoded as DNS in
  `nixmod-system/modules/system/networking.nix`.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| URL shows the **router login** | Device isn't using Pi-hole for DNS (VPN, browser "secure DNS", corporate agent). Check with `dig +short home.nikmen.duckdns.org` — must be `192.168.2.7` at home. |
| Caddy container keeps **restarting** | Caddyfile syntax error: `docker logs --tail 20 caddy`. Snippets `(sso)`/`(svc)` must be defined before they're imported. |
| **502** after Google login | Service not running or wrong port: `docker compose ps`, `curl localhost:<port>`. |
| Google says **redirect_uri_mismatch** | The only redirect URI must be `https://auth.nikmen.duckdns.org:8443/oauth2/callback`. |
| oauth2-proxy **restart loop** | `docker compose logs oauth2-proxy` — usually the cookie secret (must be 32 chars: `openssl rand -hex 16`). |
| Cockpit shows **Connection failed** / login loop | Origin not allowed: `sudo sh scripts/setup-native.sh`, then `journalctl -u cockpit -n 30`. |
