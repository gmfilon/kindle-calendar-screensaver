#!/bin/sh
# Opt-in, event-driven LAN screensaver listener. No boot hook or polling.
set -eu
umask 077

# KPM runs launch.sh in its foreground console. Detach the actual listener so
# the command returns to the library while the worker waits on LIPC events.
if [ "${1:-}" != --worker ]; then
    ROOT=${CALENDAR_CHECK_ROOT:-/mnt/us/kindle-calendar-check}
    PIDFILE=${CALENDAR_WEB_PIDFILE:-/tmp/kindle-calendar-web.pid}
    LOG="$ROOT/calendar-web.log"
    [ -d "$ROOT" ] && [ ! -L "$ROOT" ] || { echo 'Calendar web: diagnostic directory missing'; exit 1; }
    [ -r "$ROOT/OWNER.txt" ] && grep -qx 'kindle-calendar-check-v1' "$ROOT/OWNER.txt" || {
        echo 'Calendar web: owner marker mismatch'; exit 1;
    }
    if [ -f "$PIDFILE" ] && [ ! -L "$PIDFILE" ]; then
        old_pid=$(cat "$PIDFILE" 2>/dev/null || :)
        case "$old_pid" in
            ''|*[!0-9]*) ;;
            *)
                if [ -r "/proc/$old_pid/cmdline" ] &&
                    tr '\000' ' ' <"/proc/$old_pid/cmdline" | grep -q '/kpm/packages/cw/launch.sh'; then
                    echo 'Calendar web listener is already running.'
                    exit 0
                fi
                ;;
        esac
    fi
    command -v nohup >/dev/null 2>&1 || { echo 'Calendar web: nohup missing'; exit 1; }
    nohup /bin/sh "$0" --worker </dev/null >/dev/null 2>&1 &
    # Wait for event subscription readiness, while keeping KPM responsive.
    for delay in 1 1 1 1 1 1 1 1 1 1 1 1 1 1 1; do
        started_pid=''
        if [ -f "$PIDFILE" ] && [ ! -L "$PIDFILE" ]; then
            started_pid=$(cat "$PIDFILE" 2>/dev/null || :)
        fi
        case "$started_pid" in
            ''|*[!0-9]*) ;;
            *)
                if [ -r "$LOG" ] &&
                    grep -Fqx "LISTENER_PID=$started_pid" "$LOG" &&
                    grep -Fqx "EVENT_LISTENER_READY=$started_pid" "$LOG" &&
                    kill -0 "$started_pid" 2>/dev/null; then
                    echo 'Calendar web listener started; returning to library.'
                    exit 0
                fi
                ;;
        esac
        sleep "$delay"
    done
    if [ -r "$LOG" ]; then
        echo 'Calendar web listener did not become ready. Check calendar-web.log.'
    else
        echo 'Calendar web listener did not start. Check Kindle prerequisites.'
    fi
    exit 1
fi
shift

ROOT=${CALENDAR_CHECK_ROOT:-/mnt/us/kindle-calendar-check}
DEVICE_CONFIG=${CALENDAR_WEB_CONFIG:-/mnt/us/kindle-calendar-web/pi-host}
FBINK=${CALENDAR_FBINK:-/var/local/kmc/bin/fbink}
FB_SYS=${CALENDAR_SYSFS_FB0:-/sys/class/graphics/fb0}
POWERD=com.lab126.powerd
BLANKET=com.lab126.blanket
RESTORE=${CALENDAR_SCREEN_RESTORE:-/tmp/kindle-calendar-screen-restore}
PIDFILE=${CALENDAR_WEB_PIDFILE:-/tmp/kindle-calendar-web.pid}
SHIELD_MARKER=${CALENDAR_WEB_SHIELD_MARKER:-/tmp/kindle-calendar-web-shield.path}
SHIELD_EXPECTED=0d3661b6a5102eb268474d2ad52d9f89ed69eb60f163e1630eea4b315ef99f47
ENTER_STATE=screenSaver

die() { echo "Calendar web: $*" >&2; exit 1; }
LOG=calendar-web.log
[ -d "$ROOT" ] && [ ! -L "$ROOT" ] || die 'diagnostic directory missing or unsafe'
[ -r "$ROOT/OWNER.txt" ] && grep -qx 'kindle-calendar-check-v1' "$ROOT/OWNER.txt" || die 'owner marker mismatch'
exec 9>"$ROOT/calendar-web.lock"
if ! flock -n 9 2>>"$ROOT/$LOG"; then
    echo 'Calendar web: could not acquire display lock' >>"$ROOT/$LOG"
    exit 1
fi
exec 4>>"$ROOT/$LOG"
exec 2>&4

prop() { timeout -k 2 3 lipc-get-prop "$POWERD" "$1"; }
blanket_modules() { timeout -k 2 3 lipc-get-prop "$BLANKET" load; }
has_module() { printf '%s\n' "$1" | tr '[:space:]' '\n' | grep -qx "$2"; }
is_sleep_screen() {
    state=$(prop state) || return 1
    [ "$state" = "$ENTER_STATE" ] || [ "$state" = readyToSuspend ]
}
wait_for_sleep_state() {
    for delay in 0 1 1; do
        [ "$delay" -eq 0 ] || sleep "$delay"
        is_sleep_screen && return 0
    done
    return 1
}

wait_for_stock() {
    wanted=$1
    for delay in 0 1 1 2; do
        [ "$delay" -eq 0 ] || sleep "$delay"
        modules=$(blanket_modules) || continue
        current=absent
        has_module "$modules" screensaver && current=present
        [ "$current" != "$wanted" ] || return 0
    done
    return 1
}

restore_stock() {
    if ! { [ -f "$RESTORE" ] && [ ! -L "$RESTORE" ] && grep -qx screensaver "$RESTORE"; }; then
        echo 'RESTORE_ERROR=invalid recovery marker' >&4
        return 1
    fi
    modules=$(blanket_modules) || { echo 'RESTORE_ERROR=could not query Blanket' >&4; return 1; }
    printf 'RESTORE_MODULES_BEFORE=%s\n' "$modules" >&4
    if ! has_module "$modules" screensaver; then
        timeout -k 2 3 lipc-set-prop "$BLANKET" load screensaver >&4 ||
            echo 'RESTORE_LOAD_REQUEST_FAILED=1' >&4
        wait_for_stock present || { echo 'RESTORE_ERROR=module not confirmed after load' >&4; return 1; }
        modules=$(blanket_modules) || :
        printf 'RESTORE_MODULES_AFTER=%s\n' "$modules" >&4
    fi
    rm -f "$RESTORE" || return 1
    echo 'STOCK_RENDERER_RESTORED=1' >&4
}

check_stock_only() {
    modules=$(blanket_modules) || { echo 'CYCLE_SKIPPED=could not read Blanket state' >&4; return 1; }
    printf 'BLANKET_MODULES=%s\n' "$modules" >&4
    has_module "$modules" screensaver || { echo 'CYCLE_SKIPPED=standard screensaver is not loaded' >&4; return 1; }
    if has_module "$modules" ad_screensaver; then
        echo 'CYCLE_SKIPPED=ad renderer loaded; leaving all renderers untouched' >&4
        return 1
    fi
    return 0
}

check_geometry() {
    [ "$(cat "$FB_SYS/virtual_size")" = '1272,3392' ] || { echo 'FRAMEBUFFER_CHECK_FAILED=geometry' >&4; return 1; }
    [ "$(cat "$FB_SYS/bits_per_pixel")" = '8' ] || { echo 'FRAMEBUFFER_CHECK_FAILED=depth' >&4; return 1; }
    [ "$(cat "$FB_SYS/rotate")" = '0' ] || { echo 'FRAMEBUFFER_CHECK_FAILED=rotation' >&4; return 1; }
}

check_png_native() {
    [ -f "$IMAGE" ] && [ ! -L "$IMAGE" ] || return 1
    bytes=$(wc -c <"$IMAGE" | tr -d '[:space:]') || return 1
    case "$bytes" in ''|*[!0-9]*) return 1 ;; esac
    [ "$bytes" -ge 100 ] && [ "$bytes" -le 5242880 ] || return 1
    # PNG signature + IHDR; native PW6 dimensions after the landscape-to-panel
    # 270-degree export are 1272×1696. The physical button is at the left.
    set -- $(od -An -N24 -tx1 "$IMAGE") || return 1
    [ "$#" -eq 24 ] || return 1
    [ "$1 $2 $3 $4 $5 $6 $7 $8" = '89 50 4e 47 0d 0a 1a 0a' ] || return 1
    [ "$9 ${10} ${11} ${12}" = '00 00 00 0d' ] || return 1
    [ "${13} ${14} ${15} ${16}" = '49 48 44 52' ] || return 1
    [ "${17} ${18} ${19} ${20}" = '00 00 04 f8' ] || return 1
    [ "${21} ${22} ${23} ${24}" = '00 00 06 a0' ] || return 1
}

signal_shield() {
    [ -s "$SHIELD_DIR/pid" ] || return 1
    shield_pid=$(cat "$SHIELD_DIR/pid") || return 1
    case "$shield_pid" in ''|*[!0-9]*) return 1 ;; esac
    [ "$(readlink "/proc/$shield_pid/exe")" = "$SHIELD" ] || return 1
    kill "-$1" "$shield_pid"
}

start_shield() {
    SHIELD_DIR=$(mktemp -d /tmp/kindle-calendar-web-shield.XXXXXX) || die 'could not create shield work directory'
    (set -C; printf '%s\n' "$SHIELD_DIR" >"$SHIELD_MARKER") || die 'could not record shield recovery path'
    DISPLAY=:0 /bin/sh -c '
        printf "%s\n" "$$" >"$1" || exit 1
        exec "$2"
    ' shield "$SHIELD_DIR/pid" "$SHIELD" >"$SHIELD_DIR/log" 2>&1 9>&- &
    SHIELD_RUNNER=$!
    for attempt in 1 2 3; do
        if grep -q '^screensaver_shield: active,' "$SHIELD_DIR/log" && signal_shield 0; then
            echo 'SHIELD_READY=1' >&4
            return 0
        fi
        sleep 1
    done
    die 'shield did not become ready'
}

stop_shield() {
    [ -n "$SHIELD_DIR" ] || return 0
    if [ -n "$SHIELD_RUNNER" ]; then
        signal_shield TERM || kill -TERM "$SHIELD_RUNNER" 2>/dev/null || :
        wait "$SHIELD_RUNNER" || :
    fi
    cat "$SHIELD_DIR/log" >&4 || :
    rm -f "$SHIELD_DIR/pid" "$SHIELD_DIR/log"
    rmdir "$SHIELD_DIR"
    if [ -f "$SHIELD_MARKER" ] && [ ! -L "$SHIELD_MARKER" ] &&
        [ "$(cat "$SHIELD_MARKER" 2>/dev/null)" = "$SHIELD_DIR" ]; then
        rm -f "$SHIELD_MARKER"
    fi
    SHIELD_DIR=''
    SHIELD_RUNNER=''
}

recover_stale_shield() {
    [ -e "$SHIELD_MARKER" ] || return 0
    [ -f "$SHIELD_MARKER" ] && [ ! -L "$SHIELD_MARKER" ] || {
        echo 'SHIELD_RECOVERY_FAILED=invalid marker' >&4
        return 1
    }
    stale_dir=$(cat "$SHIELD_MARKER" 2>/dev/null) || return 1
    case "$stale_dir" in /tmp/kindle-calendar-web-shield.*) ;; *)
        echo 'SHIELD_RECOVERY_FAILED=unexpected path' >&4
        return 1
        ;;
    esac
    if [ -d "$stale_dir" ] && [ ! -L "$stale_dir" ] &&
        [ -f "$stale_dir/pid" ] && [ ! -L "$stale_dir/pid" ]; then
        stale_pid=$(cat "$stale_dir/pid" 2>/dev/null || :)
        case "$stale_pid" in ''|*[!0-9]*) stale_pid='' ;; esac
        if [ -n "$stale_pid" ] &&
            [ "$(readlink "/proc/$stale_pid/exe" 2>/dev/null || :)" = "$SHIELD" ]; then
            kill -TERM "$stale_pid" 2>/dev/null || :
            for delay in 1 1 1; do
                [ "$(readlink "/proc/$stale_pid/exe" 2>/dev/null || :)" = "$SHIELD" ] || break
                sleep "$delay"
            done
            if [ "$(readlink "/proc/$stale_pid/exe" 2>/dev/null || :)" = "$SHIELD" ]; then
                echo 'SHIELD_RECOVERY_FAILED=shield did not stop; preserving recovery markers' >&4
                return 1
            fi
        fi
        rm -f "$stale_dir/pid" "$stale_dir/log"
        rmdir "$stale_dir" 2>/dev/null || :
    elif [ -d "$stale_dir" ] && [ ! -L "$stale_dir" ]; then
        rm -f "$stale_dir/pid" "$stale_dir/log"
        rmdir "$stale_dir" 2>/dev/null || :
    fi
    rm -f "$SHIELD_MARKER"
    echo 'STALE_SHIELD_RECOVERED=1' >&4
}

IMAGE=''
HEADERS=''
SHIELD_DIR=''
SHIELD_RUNNER=''
DREW=0
RESTORE_NEEDED=0
ACTIVE=0
EVENT_DIR=''
EVENT_FIFO=''
SLEEP_MONITOR_PID=''
WAKE_MONITOR_PID=''
cleanup() {
    result=$?
    trap - EXIT HUP INT TERM
    if [ -n "$EVENT_DIR" ]; then
        for child_pid_file in "$EVENT_DIR/sleep-lipc.pid" "$EVENT_DIR/wake-lipc.pid"; do
            if [ -r "$child_pid_file" ]; then
                child_pid=$(cat "$child_pid_file" 2>/dev/null || :)
                case "$child_pid" in ''|*[!0-9]*) ;; *) kill -TERM "$child_pid" 2>/dev/null || : ;; esac
            fi
        done
    fi
    for monitor_pid in "$SLEEP_MONITOR_PID" "$WAKE_MONITOR_PID"; do
        case "$monitor_pid" in ''|*[!0-9]*) continue ;; esac
        kill -TERM "$monitor_pid" 2>/dev/null || :
        for delay in 1 1 1; do
            kill -0 "$monitor_pid" 2>/dev/null || break
            sleep "$delay"
        done
        kill -KILL "$monitor_pid" 2>/dev/null || :
        wait "$monitor_pid" 2>/dev/null || :
    done
    if ! stop_shield; then
        echo 'SHIELD_CLEANUP_FAILED=1' >&4
        result=1
    fi
    if [ "$RESTORE_NEEDED" -eq 1 ] && ! restore_stock; then
        echo 'STOCK_RENDERER_RESTORE_FAILED=1' >&4
        result=1
    fi
    if [ "$DREW" -eq 1 ] || [ "$RESTORE_NEEDED" -eq 1 ] || [ -n "$SHIELD_RUNNER" ]; then
        if DISPLAY=:0 timeout -k 2 5 "$XREFRESH" >&4; then
            echo 'UI_REDRAW_REQUESTED=1' >&4
        else
            echo 'UI_REDRAW_FAILED=1' >&4
            result=1
        fi
    fi
    [ -z "$IMAGE" ] || rm -f "$IMAGE"
    [ -z "$HEADERS" ] || rm -f "$HEADERS"
    if [ -r "$PIDFILE" ] && [ "$(cat "$PIDFILE" 2>/dev/null)" = "$$" ]; then
        rm -f "$PIDFILE"
    fi
    echo "EXIT_STATUS=$result" >&4
    if [ -n "$EVENT_DIR" ]; then
        exec 3<&- 2>/dev/null || :
        rm -f "$EVENT_FIFO" "$EVENT_DIR/sleep-lipc.pid" "$EVENT_DIR/wake-lipc.pid"
        rmdir "$EVENT_DIR" 2>/dev/null || :
    fi
    exit "$result"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

discard_candidate() {
    [ -z "$IMAGE" ] || rm -f "$IMAGE"
    [ -z "$HEADERS" ] || rm -f "$HEADERS"
    IMAGE=''
    HEADERS=''
}

restore_cycle() {
    redraw_needed=0
    if [ "$DREW" -eq 1 ] || [ "$RESTORE_NEEDED" -eq 1 ] || [ -n "$SHIELD_RUNNER" ]; then
        redraw_needed=1
    fi
    echo 'RESTORING_AFTER_WAKE=1' >&4
    stop_shield || return 1
    if [ "$RESTORE_NEEDED" -eq 1 ]; then
        restore_stock || return 1
        RESTORE_NEEDED=0
    fi
    if [ "$redraw_needed" -eq 1 ]; then
        DISPLAY=:0 timeout -k 2 5 "$XREFRESH" >&4 || return 1
        echo 'UI_REDRAW_REQUESTED=1' >&4
    fi
    discard_candidate
    DREW=0
    ACTIVE=0
}

handle_sleep_entry() {
    echo 'SLEEP_EVENT_EPOCH='"$(date +%s)" >&4
    wait_for_sleep_state || { echo 'CYCLE_SKIPPED=powerd did not publish sleep state; stock renderer untouched' >&4; return 0; }

    IMAGE=$(mktemp "$ROOT/calendar-web-image.XXXXXX") || {
        echo 'FETCH_FAILED=could not create temporary image; stock renderer untouched' >&4
        return 0
    }
    HEADERS=$(mktemp "$ROOT/calendar-web-headers.XXXXXX") || {
        discard_candidate
        echo 'FETCH_FAILED=could not create temporary headers; stock renderer untouched' >&4
        return 0
    }
    if ! HTTP_STATUS=$(timeout -k 1 4 curl --silent --show-error \
        --connect-timeout 2 --max-time 3 --max-filesize 5242880 \
        --header 'Cache-Control: no-cache' \
        --dump-header "$HEADERS" --output "$IMAGE" --write-out '%{http_code}' "$URL"); then
        echo 'FETCH_FAILED=network/timeout; stock renderer untouched' >&4
        discard_candidate
        return 0
    fi
    printf 'HTTP_STATUS=%s\n' "$HTTP_STATUS" >&4
    case "$HTTP_STATUS" in
        204)
            echo 'CALENDAR_DISABLED=1; stock renderer untouched' >&4
            discard_candidate
            return 0
            ;;
        200) ;;
        *) echo 'FETCH_FAILED=unexpected HTTP status; stock renderer untouched' >&4
           discard_candidate
           return 0 ;;
    esac
    if ! grep -iq '^Content-Type:[[:space:]]*image/png' "$HEADERS" || ! check_png_native; then
        echo 'FETCH_FAILED=invalid PNG response; stock renderer untouched' >&4
        discard_candidate
        return 0
    fi
    if actual=$(sha256sum "$IMAGE"); then
        printf 'IMAGE_SHA256=%s\n' "${actual%% *}" >&4
    else
        echo 'FETCH_FAILED=could not hash PNG; stock renderer untouched' >&4
        discard_candidate
        return 0
    fi

    # The stock renderer remains untouched until the response and image pass
    # validation and the framebuffer/shield prerequisites are known.
    if ! is_sleep_screen; then
        echo 'CYCLE_SKIPPED=left sleep screen during fetch; stock renderer untouched' >&4
        discard_candidate
        return 0
    fi
    if ! check_stock_only; then
        discard_candidate
        return 0
    fi
    if ! check_geometry || ! timeout -k 2 5 "$FBINK" -v </dev/null >&4; then
        echo 'CYCLE_SKIPPED=display preflight failed; stock renderer untouched' >&4
        discard_candidate
        return 0
    fi
    (set -C; printf 'screensaver\n' >"$RESTORE") || return 1
    RESTORE_NEEDED=1
    timeout -k 2 3 lipc-set-prop "$BLANKET" unload screensaver >&4 || return 1
    wait_for_stock absent || return 1
    modules=$(blanket_modules) || return 1
    printf 'BLANKET_MODULES_AFTER_UNLOAD=%s\n' "$modules" >&4
    if has_module "$modules" ad_screensaver || ! is_sleep_screen; then
        echo 'CYCLE_ABORTED=during transition; restoring stock renderer' >&4
        restore_cycle || return 1
        return 0
    fi
    start_shield
    if ! is_sleep_screen; then
        echo 'CYCLE_ABORTED=left sleep screen before draw' >&4
        restore_cycle || return 1
        return 0
    fi
    echo 'SLEEP_DRAW_BEGIN=1' >&4
    DREW=1
    timeout -k 2 15 "$FBINK" -f -w -W GC16 -i "$IMAGE" >&4 || return 1
    echo 'IMAGE_REFRESH_CONFIRMED=1' >&4
    printf 'DRAW_COMPLETE_EPOCH=%s\n' "$(date +%s)" >&4
    ACTIVE=1
    return 0
}

echo 'Calendar LAN screensaver event listener' >&4
ulimit -c 0
command -v timeout >/dev/null || die 'timeout missing'
command -v sha256sum >/dev/null || die 'sha256sum missing'
command -v od >/dev/null || die 'od missing; cannot validate images'
command -v curl >/dev/null || die 'curl missing; listener not started'
command -v lipc-wait-event >/dev/null || die 'lipc-wait-event missing; listener not started'
command -v mkfifo >/dev/null || die 'mkfifo missing; listener not started'
command -v flock >/dev/null || die 'flock missing; listener not started'
XREFRESH=$(command -v xrefresh) || XREFRESH=''
printf 'XREFRESH=%s\n' "${XREFRESH:-missing}" >&4
[ -x "$FBINK" ] || die 'FBInk missing'
[ -n "$XREFRESH" ] || die 'xrefresh missing; listener not started'
[ -f "$DEVICE_CONFIG" ] && [ ! -L "$DEVICE_CONFIG" ] || die 'Pi host not configured; listener not started'
PI_HOST=$(sed -n '1p' "$DEVICE_CONFIG" | tr -d '\r')
case "$PI_HOST" in
    ''|*[!A-Za-z0-9.-]*|.*|*.) die 'invalid Pi host; listener not started' ;;
esac
URL="http://$PI_HOST:8080/api/screensaver.png"
printf 'SERVICE_URL=%s\n' "$URL" >&4
[ "$(prop state)" = active ] || die 'launch from the active library'
[ "$(prop isCharging)" = 0 ] || die 'disconnect USB before starting the listener'
check_geometry
HELP=$(timeout -k 2 5 "$FBINK" --help) || die 'FBInk help failed; listener not started'
printf '%s\n' "$HELP" | grep -q 'Image=Yes' || die 'FBInk has no image support; listener not started'
timeout -k 2 5 "$FBINK" -v </dev/null >&4 || die 'FBInk init failed; listener not started'
SHIELD=$(readlink -f "$(dirname "$0")/screensaver_shield") || die 'shield binary missing; listener not started'
actual_shield=$(sha256sum "$SHIELD") || die 'could not verify shield binary'
[ "${actual_shield%% *}" = "$SHIELD_EXPECTED" ] || die 'shield checksum mismatch; listener not started'
chmod 700 "$SHIELD" || die 'could not make shield executable'
timeout -k 2 5 /lib/ld-linux-armhf.so.3 --list "$SHIELD" >&4 || die 'shield dependencies missing'
[ "$(prop state)" = active ] || die 'Kindle left the active library during startup'

# Restore a prior interrupted cycle before starting the LIPC listeners.
if [ -e "$RESTORE" ] || [ -L "$RESTORE" ]; then
    recover_stale_shield || die 'could not stop stale shield before renderer recovery'
    restore_stock || die 'stock renderer recovery failed'
    RESTORE_NEEDED=0
else
    recover_stale_shield || die 'could not stop stale shield'
fi
if [ -L "$PIDFILE" ]; then
    die 'listener PID path is a symlink; refusing to continue'
elif [ -e "$PIDFILE" ]; then
    # The display flock is already held by this process, so no live cw listener
    # owns this file. Recover a stale regular PID marker left by a crash.
    echo 'STALE_PIDFILE_REMOVED=1' >&4
    rm -f "$PIDFILE" || die 'could not remove stale PID file'
fi
printf '%s\n' "$$" >"$PIDFILE" || die 'could not create listener pid file'
EVENT_DIR=$(mktemp -d /tmp/kindle-calendar-web-events.XXXXXX) || die 'could not create event directory'
EVENT_FIFO="$EVENT_DIR/events"
mkfifo "$EVENT_FIFO" || die 'could not create event FIFO'

watch_events() {
    name=$1
    event_names=$2
    (
        LIPC_PID=''
        trap 'kill -TERM "$LIPC_PID" 2>/dev/null || :; wait 2>/dev/null || :; exit 0' HUP INT TERM
        lipc-wait-event -m "$POWERD" "$event_names" >"$EVENT_FIFO" 2>>"$ROOT/$LOG" &
        LIPC_PID=$!
        printf '%s\n' "$LIPC_PID" >"$EVENT_DIR/$name-lipc.pid"
        if wait "$LIPC_PID"; then monitor_rc=0; else monitor_rc=$?; fi
        printf '__CW_EVENT_LISTENER_EXIT__ %s %s\n' "$name" "$monitor_rc" >"$EVENT_FIFO"
    ) 9>&- &
    if [ "$name" = sleep ]; then SLEEP_MONITOR_PID=$!; else WAKE_MONITOR_PID=$!; fi
}
watch_events sleep goingToScreenSaver
watch_events wake outOfScreenSaver,goingToPasswdDlg
exec 3<"$EVENT_FIFO"
echo "EVENT_LISTENER_READY=$$" >&4
printf 'LISTENER_PID=%s\n' "$$" >&4
while IFS= read -r EVENT_LINE <&3; do
    printf 'EVENT=%s\n' "$EVENT_LINE" >&4
    case "$EVENT_LINE" in
        '__CW_EVENT_LISTENER_EXIT__'*)
            echo "EVENT_LISTENER_EXITED=$EVENT_LINE" >&4
            exit 1
            ;;
        *goingToScreenSaver*)
            if [ "$ACTIVE" -eq 0 ]; then
                handle_sleep_entry || exit 1
            else
                echo 'DUPLICATE_SLEEP_EVENT=1' >&4
            fi
            ;;
        *goingToPasswdDlg*)
            if [ "$ACTIVE" -eq 1 ]; then
                signal_shield USR1 || echo 'PIN_SHIELD_SIGNAL_FAILED=1' >&4
            fi
            ;;
        *outOfScreenSaver*)
            [ "$ACTIVE" -eq 0 ] || restore_cycle || exit 1
            ;;
    esac
done
echo 'EVENT_FIFO_CLOSED=1' >&4
exit 1
