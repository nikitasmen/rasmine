#!/bin/sh
# One-time host setup: mount the HDD on /srv at boot, and make Docker wait for it.
# Safe to re-run. Usage on the Pi: sudo sh setup-mount.sh [/dev/sda1]
set -e
DEV=${1:-/dev/sda1}
UUID=$(blkid -s UUID -o value "$DEV")
TYPE=$(blkid -s TYPE -o value "$DEV")
[ -n "$UUID" ] || { echo "no filesystem UUID on $DEV" >&2; exit 1; }

# nofail: the Pi must still boot (Pi-hole = house DHCP/DNS) if the disk dies.
if grep -qE '^[^#]*[[:space:]]/srv[[:space:]]' /etc/fstab; then
  echo "fstab already has /srv, leaving it alone:"; grep -E '[[:space:]]/srv[[:space:]]' /etc/fstab
else
  cp /etc/fstab /etc/fstab.bak
  echo "UUID=$UUID /srv $TYPE defaults,nofail,x-systemd.device-timeout=30s 0 2" >> /etc/fstab
  echo "added /srv to /etc/fstab (backup: /etc/fstab.bak)"
fi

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

systemctl daemon-reload
mount -a
findmnt /srv
systemctl restart docker
echo "OK: /srv mounted, docker running"
