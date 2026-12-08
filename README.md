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
   │                   (only emails in oauth2/emails.txt; admin = ADMIN_EMAILS in caddy/.env)
   ▼
service on localhost:<port>
```

Login happens once at `auth.nikmen.duckdns.org:8443`; the cookie is shared
across all subdomains.

## What runs where

| Name      | URL subdomain               | Runs as                             | Port      | Config             |
| --------- | --------------------------- | ----------------------------------- | --------- | ------------------ |
| Caddy     | —                           | Docker (host net)                   | 443, 8443 | `caddy/`           |
| SSO       | `auth`                      | Docker                              | 4180      | `oauth2/`          |
| Files     | `files`                     | Docker                              | 8080      | `filebrowser/`     |
| Home      | `home`                      | homepage                            | 3000      | `homepage/config/` |
| Pi-hole   | `pihole`                    | native (DNS + DHCP)                 | 8081      | Pi-hole web UI     |
| Cockpit   | `cockpit`                   | native                              | 9090      | `/etc/cockpit/`    |
| Dockge    | `docker`                    | Docker                              | 5001      | `dockge/`          |
| Park sync | `park` (SSO on /login only) | Docker (built from WhereIpark repo) | 3005      | `park/`            |
| Syncthing | `sync`                      | Docker (host net)                   | 8384      | `syncthing/`       |
| Home Asst | `ha` (no SSO: own login+2FA) | Docker (host net)                  | 8123      | `homeassistant/`   |
| Camera    | `cam` (off by default)      | Docker (`motion`, USB webcam)       | 3007      | `camera/`          |
| pwvault   | `vault` on **:9443** (no SSO: client certs) | Caddy layer4 → board (`PWVAULT_BOARD`) | 9443 | `caddy/conf/Caddyfile` |

### Camera (on/off)

`camera/` runs `motion` on the USB webcam: it records a clip per movement into
`files/Camera/<date>/` (visible in Files, pruned after 14 days) and pushes a
notification to the ntfy topic in `camera/.env` (`NTFY_TOPIC=...`; subscribe in
the ntfy app). Live view at `cam.…:8443` (page: `caddy/conf/cam/index.html`, shows "off" when the stack is stopped). It is **off by default**: Start/Stop
it in Dockge before leaving / after coming back. `start.sh` skips it
(`x-autostart: false`). Too many false alerts → raise `threshold` /
`minimum_motion_frames` in `camera/motion.conf`, then restart the stack.

### Phone photos

Syncthing copies the phone's camera folder into `/srv/files/Photos/PhotoDump` (visible in Files).
1. Phone: install Syncthing-Fork (Android) or Möbius Sync (iOS), add the Pi's device ID
   from `sync.…:8443` → Actions → Show ID.
2. Phone: share the camera folder as **Send Only**. Pi: accept it with path `/var/syncthing/PhotoDump`,
   type **Receive Only**, and in Advanced tick **Ignore Delete**, so clearing space on the
   phone doesn't delete the copies on the Pi.

### Home Assistant (lights follow the phone)

`homeassistant/config/automations.yaml` turns the LED strips on when the phone joins the
Wi-Fi and off when it leaves. Reverse-proxy trust (Caddy = `127.0.0.1`, `::1`) lives in
Settings → System → Network, not in git; on a fresh install set it there, otherwise every request through Caddy gets 400.
One-time setup at `ha.…:8443`:
1. Pi-hole → DHCP → give the phone a static lease (and turn off "private/random MAC" for the home Wi-Fi on the phone).
2. Add the **Ping (ICMP)** integration with that IP. In its options set *consider home* to ~180 s,
   because phones sleep their Wi-Fi and would otherwise flicker the lights.
3. Add **TP-Link Smart Home** (Tapo login) for the Tapo strip, and the matching integration for the second strip.
4. Phone: Home Assistant Companion app (server `https://ha.…:8443`, no SSO on that host), location permission **denied**;
   enable the *Network type* (Android) / *Connection type* (iPhone) sensor. Leaving is detected instantly by it; Ping handles arriving.
5. `automations.yaml` uses the real entity IDs (`device_tracker.phone`, `sensor.armor_22_network_type`,
   `light.living_room_tv_strip`); after a new phone or light, update them there.

### pwvault (the password vault board)

The vault lives only on the ESP32 board. Caddy's layer4 listener on :9443 passes the TLS stream to the board's
:443 without opening it: the board's mutual TLS (pinned server cert,
per-device client certs, BOOT-button approvals) is the whole access control, so there's no SSO and the Pi only
ever sees ciphertext. One-time setup:
1. Pi-hole → DHCP: give the board a static lease, and put it in `caddy/.env` as `PWVAULT_BOARD=<board ip>:443`
   (then `docker compose up -d --force-recreate` in `caddy/`). Unset, :9443 refuses connections; nothing else breaks.
2. Router: map TCP 9443 → 192.168.2.7:9443. **Never** map the board's pairing port 8444.
3. Pair every device with the board directly, at home (its QR has the LAN IP), then change the board's address on
   that device to `vault.nikmen.duckdns.org:9443` (desktop: Devices → Change address, TUI `c N`; Android:
   Settings → Hosts). The Pi-hole wildcard sends that name to the Pi at home, DuckDNS outside.
4. Android: Private DNS must be off or Automatic, or at home the name skips Pi-hole and needs hairpin NAT.

If the Pi is down the board is unreachable by name; the apps keep working offline, and a device can be pointed
back at the board's LAN IP meanwhile. Caddy's access log (and so CrowdSec) doesn't see layer4 traffic; the firewall
bouncer still drops IPs CrowdSec has banned.

Pi-hole and Cockpit are native on purpose: Cockpit manages the host itself,
and Pi-hole runs DHCP/DNS for the whole house — it must not depend on Docker.
Their web UIs are bound to `127.0.0.1` like everything else, so the LAN can't
skip TLS + SSO via `192.168.2.7:<port>`: `sudo sh scripts/setup-native.sh`.
The same script enables `ufw`: inbound only SSH/DNS/:80 from the LAN, DHCP,
and Caddy on 443/8443. Opening a new port means a `ufw allow` line there.

## Layout

```
/srv/
├── dockge/              # compose.yml, data/ — the web UI that manages every folder below
├── caddy/               # compose.yml, Dockerfile (Caddy + duckdns plugin), Caddyfile, data/ (certs), .env
├── oauth2/              # compose.yml, .env (Google client + cookie secret), emails.txt
├── filebrowser/         # compose.yml, data/ (db + config)
├── homepage/            # compose.yml, config/ (dashboard yaml + custom.css), .env (widget secrets)
└── files/               # the actual files served by File Browser (games/ = RomM library)
```

Not in git (see `.gitignore`): every `.env`, `oauth2/emails.txt`,
`caddy/data/`, `filebrowser/data/`, `files/`.

Every folder with a `compose.yml` is its own compose project ("stack"), so a
broken file only takes down its own service. Dockge (`docker.…:8443`) shows each
one with Start / Stop / Update / Logs and edits the files in place, so its
changes show up in `git diff`. The CLI works too: `cd /srv/<name> && docker compose …`.

## Add a service

1. In Dockge: **+ Compose** (or `mkdir /srv/<name>` and write `compose.yml`).
   **Bind ports to localhost** (`127.0.0.1:<port>:<port>`) — otherwise anyone
   on the Wi-Fi can reach it directly and skip the SSO.
2. Add `import svc <name> <port>` to `caddy/Caddyfile`
   (for anything special — static files, redirects — write a `@<name>` block instead).
3. Deploy it in Dockge, then apply the Caddyfile and commit:
   ```bash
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
# Day to day: Dockge. CLI equivalents, per folder:
cd /srv/<name>
docker compose ps                         # status
docker compose logs -f                    # logs
docker compose up -d                      # (re)start after editing compose.yml
docker compose pull && docker compose up -d --build   # update the image
sudo /srv/scripts/start.sh                # bring up every folder
docker exec caddy caddy validate --config /etc/caddy/Caddyfile   # check before reload
docker exec caddy caddy reload   --config /etc/caddy/Caddyfile   # apply Caddyfile, no downtime
```

## Logs (all apps, one place)

Every container logs to journald (`sudo sh scripts/setup-logs.sh`, one time), so
**Cockpit → Logs** (`cockpit.…:8443`) shows Docker apps next to Pi-hole, ssh, ufw, cron…
Filter by *Identifier* (= container name) or priority; stderr lines are priority *error*
(many apps log everything to stderr, so that filter is noisy). CLI:
`journalctl -f CONTAINER_NAME=caddy`, `journalctl -p err --since today`.
`docker logs` and Dockge's Logs still work. Caddy's access log is a file
(`caddy/data/logs/`, read by CrowdSec), not in the journal. Journal capped at 500 MB.

## Access control

- Who may log in: one email per line in `oauth2/emails.txt` (admins + invited guests), then
  `cd /srv/oauth2 && docker compose up -d --force-recreate`. Never add `--email-domain=*`.
- Guests (in `emails.txt` only) can open Filebrowser share links (`files.…/public/*`), nothing else.
- Admins: also in `ADMIN_EMAILS=a@gmail.com,b@gmail.com` in `caddy/.env`, then
  `cd /srv/caddy && docker compose up -d --force-recreate` (env is read at start).
  Checked by Caddy's `forward_auth ... ?allowed_emails=` in the `(sso)` block; fails closed if empty.
- Who came in: `docker logs oauth2-proxy` (email + IP per request).
- Secrets live in `oauth2/.env`, `caddy/.env` and `homepage/.env` (`chmod 600`).
  `homepage/.env` holds `HOMEPAGE_VAR_PIHOLE_KEY` (Pi-hole app password),
  `HOMEPAGE_VAR_UPTIMEROBOT_KEY` (UptimeRobot monitor-specific API key for the auth `/ping` monitor) and
  `HOMEPAGE_VAR_KUMA_SLUG` (slug of an Uptime Kuma status page). After editing a
  `.env`, recreate the container (`docker compose up -d --force-recreate` in its folder); a restart
  does not reread it.

## Storage

- `/srv` is the USB HDD (`/dev/sda1`), mounted via `/etc/fstab` with `nofail`
  so the Pi still boots (and Pi-hole still serves DHCP/DNS) if the disk dies.
  Boot waits up to 120 s for it (`x-systemd.device-timeout`): after a power cut the
  disk can be slow to spin up, and a missed mount leaves Docker down until someone runs `mount -a`.
- Hardware watchdog (`/etc/systemd/system.conf.d/watchdog.conf`, 14 s): a frozen Pi reboots itself.
- Docker's data-root is `/srv/docker`; a drop-in
  (`docker.service.d/wait-for-srv.conf`, `RequiresMountsFor=/srv`) makes
  Docker wait for the disk instead of failing.
- The empty `/srv` mount point on the SD card is immutable, so nothing can
  write there while the disk is unmounted.
- Set up all of these with `sudo sh scripts/setup-mount.sh` (safe to re-run).
- After a power cut, if Docker fails with `mkdir /srv/docker: operation not
permitted`, the disk isn't mounted: `sudo mount -a`, then
  `sudo scripts/start.sh`.

## Network facts worth remembering

- **The Pi is the DHCP and DNS server.** If it's down, new devices get no
  address and nothing resolves. Emergency: router → Ρυθμίσεις → LAN →
  turn _Διακομιστής DHCP_ back on.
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

| Symptom                                          | Cause / fix                                                                                                                                                       |
| ------------------------------------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| URL shows the **router login**                   | Device isn't using Pi-hole for DNS (VPN, browser "secure DNS", corporate agent). Check with `dig +short home.nikmen.duckdns.org` — must be `192.168.2.7` at home. |
| Caddy container keeps **restarting**             | Caddyfile syntax error: `docker logs --tail 20 caddy`. Snippets `(sso)`/`(svc)` must be defined before they're imported.                                          |
| **502** after Google login                       | Service not running or wrong port: `docker ps`, `curl localhost:<port>`.                                                                                          |
| Google says **redirect_uri_mismatch**            | The only redirect URI must be `https://auth.nikmen.duckdns.org:8443/oauth2/callback`.                                                                             |
| oauth2-proxy **restart loop**                    | `docker logs oauth2-proxy` — usually the cookie secret (must be 32 chars: `openssl rand -hex 16`).                                                                |
| Cockpit shows **Connection failed** / login loop | Origin not allowed: `sudo sh scripts/setup-native.sh`, then `journalctl -u cockpit -n 30`.                                                                        |
