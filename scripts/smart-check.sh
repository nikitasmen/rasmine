#!/bin/sh
# Daily SMART health → Uptime Kuma push monitor. Push URL lives in scripts/.env (gitignored).
. /srv/scripts/.env
DISK=${DISK:-/dev/sda}

out=$(/usr/sbin/smartctl -H $SMART_OPTS "$DISK" 2>&1)
if echo "$out" | grep -q PASSED; then
  status=up; msg="PASSED"
else
  status=down; msg=$(echo "$out" | grep -iE 'result|fail|error' | head -1)
  [ -n "$msg" ] || msg="smartctl failed"
fi

curl -fsS -G "$PUSH_URL" --data-urlencode "status=$status" --data-urlencode "msg=$msg" >/dev/null
