#!/bin/sh
# Stop the opt-in calendar event listener through its TERM cleanup path.
set -eu
umask 077

ROOT=${CALENDAR_CHECK_ROOT:-/mnt/us/kindle-calendar-check}
PIDFILE=${CALENDAR_WEB_PIDFILE:-/tmp/kindle-calendar-web.pid}
LOG="$ROOT/calendar-web.log"

[ -d "$ROOT" ] && [ ! -L "$ROOT" ] || exit 1
[ -r "$ROOT/OWNER.txt" ] && [ ! -L "$ROOT/OWNER.txt" ] && grep -qx 'kindle-calendar-check-v1' "$ROOT/OWNER.txt" || exit 1
command -v flock >/dev/null || exit 1
exec 9>"$ROOT/calendar-web.lock"
if flock -n 9; then
    echo 'Calendar web listener is not running.'
    exit 0
fi
[ -f "$PIDFILE" ] && [ ! -L "$PIDFILE" ] || {
    echo 'Calendar web listener is not running.'
    exit 0
}
PID=$(cat "$PIDFILE")
case "$PID" in ''|*[!0-9]*) echo 'Refusing invalid listener PID.'; exit 1 ;; esac
[ -r "/proc/$PID/cmdline" ] || {
    echo 'Listener process is gone; remove the stale PID file after checking the device.' >>"$LOG"
    exit 1
}
CMDLINE=$(tr '\000' ' ' <"/proc/$PID/cmdline")
case "$CMDLINE" in
    *'/kpm/packages/cw/launch.sh'*) ;;
    *) echo 'Refusing to signal a process that is not KPM cw.' >>"$LOG"; exit 1 ;;
esac
kill -TERM "$PID" || exit 1
for delay in 1 1 1 1 1 1; do
    [ -e "$PIDFILE" ] || {
        echo 'Calendar listener stopped; stock renderer cleanup requested.'
        exit 0
    }
    kill -0 "$PID" 2>/dev/null || break
    sleep "$delay"
done
echo 'Stop was requested, but the listener is still present. Do not force-kill it; inspect the recovery log.' >>"$LOG"
exit 1
