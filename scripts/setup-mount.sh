#!/bin/sh
# One-time host setup: mount the HDD on /srv at boot, make Docker wait for it, and enable the hardware watchdog.
# Safe to re-run. Usage on the Pi: sudo sh setup-mount.sh [/dev/sda1]
set -e
DEV=${1:-/dev/sda1}
UUID=$(blkid -s UUID -o value "$DEV")
TYPE=$(blkid -s TYPE -o value "$DEV")
[ -n "$UUID" ] || { echo "no filesystem UUID on $DEV" >&2; exit 1; }

# nofail: the Pi must still boot (Pi-hole = house DHCP/DNS) if the disk dies.
# 120s: after a power cut the USB HDD can take longer than 30s to spin up; a missed mount
# means Docker (RequiresMountsFor=/srv) never starts and nothing retries.
cp /etc/fstab /etc/fstab.bak
if grep -qE '^[^#]*[[:space:]]/srv[[:space:]]' /etc/fstab; then
  # Existing line: only set its device timeout (replace it, or append it to the options field).
  sed -i -E '/^[^#]*[[:space:]]\/srv[[:space:]]/{
    /x-systemd\.device-timeout=/s/x-systemd\.device-timeout=[^,[:space:]]*/x-systemd.device-timeout=120s/
    /x-systemd\.device-timeout=/!s/^([^[:space:]]+[[:space:]]+\/srv[[:space:]]+[^[:space:]]+[[:space:]]+[^[:space:]]+)/\1,x-systemd.device-timeout=120s/
  }' /etc/fstab
else
  echo "UUID=$UUID /srv $TYPE defaults,nofail,x-systemd.device-timeout=120s 0 2" >> /etc/fstab
fi
echo "fstab /srv line (backup: /etc/fstab.bak):"; grep -E '[[:space:]]/srv[[:space:]]' /etc/fstab

mkdir -p /etc/systemd/system/docker.service.d
printf '[Unit]\nRequiresMountsFor=/srv\n' > /etc/systemd/system/docker.service.d/wait-for-srv.conf

# Make the empty /srv mount point on the SD card immutable, so nothing can write
# there while the disk is unmounted. A plain bind of / shows the SD card's /srv
# even while the HDD is mounted on top of it.
mkdir -p /srv
tmp=$(mktemp -d)
mount --bind / "$tmp"
chattr +i "$tmp/srv"
lsattr -d "$tmp/srv"
umount "$tmp" && rmdir "$tmp"

# Hardware watchdog: if the Pi freezes, the chip reboots it (Pi's max is ~15s, so 14s).
mkdir -p /etc/systemd/system.conf.d
printf '[Manager]\nRuntimeWatchdogSec=14s\n' > /etc/systemd/system.conf.d/watchdog.conf
systemctl daemon-reexec

systemctl daemon-reload
mount -a
findmnt /srv
systemctl restart docker
echo "OK: /srv mounted, docker running"
