# Common helpers for coloros_audio_latency_fix (BusyBox ash compatible)
# Caller sets MODDIR to the module root before sourcing this file.

MODDIR=${MODDIR:-/data/adb/modules/coloros_audio_latency_fix}
LOG_FILE=/data/local/tmp/ksu-audio-latency.log
DIAG_FILE=/data/local/tmp/ksu-audio-diag.txt
CONF="$MODDIR/config/user.conf"
EXTRA_PROPS_FILE="$MODDIR/config/extra.props"
PID_FILE="$MODDIR/audio-warm.pid"
DAEMON="$MODDIR/bin/audio-warm"

# Defaults (overridden by config/user.conf)
WARM_DAEMON=1
WARM_LEGACY=1
PM_QOS_USEC=-1
DITHER=1
HW_BURST_MIN_USEC=
STANDBY_MS=86400000
DEEP_BUFFER_MEDIA=false
MMAP_POLICY=2
MMAP_EXCLUSIVE_POLICY=2
BOOST_CPU=0
BOOST_RT=0

load_config() {
    if [ -f "$CONF" ]; then
        . "$CONF"
    fi
}

log_msg() {
    printf '[%s] %s\n' "$(date '+%m-%d %H:%M:%S')" "$*" >> "$LOG_FILE" 2>/dev/null
}

find_resetprop() {
    if [ -x /data/adb/ksu/bin/resetprop ]; then
        echo /data/adb/ksu/bin/resetprop
    elif [ -x /data/adb/magisk/resetprop ]; then
        echo /data/adb/magisk/resetprop
    elif command -v resetprop >/dev/null 2>&1; then
        echo resetprop
    else
        echo ""
    fi
}

get_p() {
    /system/bin/getprop "$1" 2>/dev/null
}

# set_p NAME VALUE [noemit]
# Returns 0 if the value changed, 1 if unchanged.
# NOTE: in post-fs-data always pass "noemit" (resetprop -n) to avoid deadlock.
set_p() {
    local rp old
    old=$(get_p "$1")
    if [ "$old" = "$2" ]; then
        return 1
    fi
    rp=$(find_resetprop)
    if [ -z "$rp" ]; then
        /system/bin/setprop "$1" "$2" >/dev/null 2>&1
    elif [ "$3" = "noemit" ]; then
        "$rp" -n "$1" "$2" >/dev/null 2>&1
    else
        # Without -n, resetprop deletes ro.* first and goes through
        # property_service so onChange listeners (audioserver) are triggered.
        "$rp" "$1" "$2" >/dev/null 2>&1
    fi
    log_msg "prop $1: '$old' -> '$2' (noemit=${3:-0})"
    return 0
}

daemon_alive() {
    local pid
    [ -f "$PID_FILE" ] || return 1
    pid=$(cat "$PID_FILE" 2>/dev/null)
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
}

# Some KernelSU installers strip the executable bit from files inside the ZIP.
# Self-heal on every root entry point so the module works without manual chmod.
fix_perms() {
    chmod 0755 "$MODDIR"/*.sh "$MODDIR"/scripts/*.sh "$MODDIR/bin/audio-warm" 2>/dev/null
}
