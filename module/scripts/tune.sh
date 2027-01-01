#!/system/bin/sh
# Apply audio latency fixes. Usage:
#   tune.sh apply [noemit] [--restart-audio]
#   tune.sh restart-audio | start | stop | boost | restore | status
MODDIR=${0%/*}/..
export MODDIR
. "$MODDIR/scripts/common.sh"
load_config

apply_props() {
    local noemit="$1"
    PROPS_CHANGED=0

    if set_p ro.audio.flinger_standbytime_ms "$STANDBY_MS" "$noemit"; then PROPS_CHANGED=1; fi
    if set_p audio.deep_buffer.media "$DEEP_BUFFER_MEDIA" "$noemit"; then PROPS_CHANGED=1; fi
    if set_p aaudio.mmap_policy "$MMAP_POLICY" "$noemit"; then PROPS_CHANGED=1; fi
    if set_p aaudio.mmap_exclusive_policy "$MMAP_EXCLUSIVE_POLICY" "$noemit"; then PROPS_CHANGED=1; fi
    if [ -n "$HW_BURST_MIN_USEC" ]; then
        if set_p aaudio.hw_burst_min_usec "$HW_BURST_MIN_USEC" "$noemit"; then PROPS_CHANGED=1; fi
    fi
    if [ -f "$EXTRA_PROPS_FILE" ]; then
        while IFS='=' read -r k v; do
            case "$k" in ''|\#*) continue ;; esac
            [ -n "$v" ] || continue
            if set_p "$k" "$v" "$noemit"; then PROPS_CHANGED=1; fi
        done < "$EXTRA_PROPS_FILE"
    fi
    return 0
}

restart_audio() {
    log_msg "restarting audioserver"
    killall audioserver 2>/dev/null
    local i=0
    while [ "$i" -lt 6 ]; do
        sleep 1
        if /system/bin/pidof audioserver >/dev/null 2>&1; then
            log_msg "audioserver respawned pid=$(/system/bin/pidof audioserver)"
            return 0
        fi
        i=$((i + 1))
    done
    log_msg "WARNING: audioserver did not respawn within 6s"
    return 1
}

start_daemon() {
    [ "$WARM_DAEMON" = "1" ] || { stop_daemon; log_msg "warm daemon disabled by config"; return 0; }
    [ -x "$DAEMON" ] || { log_msg "ERROR: $DAEMON missing or not executable"; return 1; }
    # Ensure exactly one instance (install / audioserver restart may leave stale ones)
    killall audio-warm 2>/dev/null
    rm -f "$PID_FILE"
    sleep 1
    local args=""
    [ "$PM_QOS_USEC" != "-1" ] && args="$args --pm-qos=$PM_QOS_USEC"
    [ "$DITHER" = "0" ] && args="$args --pure-zero"
    [ "$WARM_LEGACY" = "0" ] && args="$args --no-legacy"

    "$DAEMON" $args >/dev/null 2>&1 &
    local pid=$!
    echo "$pid" > "$PID_FILE"
    log_msg "audio-warm started pid=$pid args='$args'"
    sleep 1
    if ! kill -0 "$pid" 2>/dev/null; then
        log_msg "WARNING: audio-warm exited immediately (check logcat -s audio-warm)"
        rm -f "$PID_FILE"
        return 1
    fi
    return 0
}

stop_daemon() {
    if [ -f "$PID_FILE" ]; then
        local pid
        pid=$(cat "$PID_FILE" 2>/dev/null)
        kill "$pid" 2>/dev/null
        log_msg "audio-warm stopped pid=$pid"
        rm -f "$PID_FILE"
    fi
    killall audio-warm 2>/dev/null
}

apply_kernel() {
    if [ "$BOOST_CPU" = "1" ]; then
        local g
        for g in /sys/devices/system/cpu/cpufreq/policy*/scaling_governor; do
            [ -w "$g" ] && echo performance > "$g" 2>/dev/null
        done
        log_msg "kernel: CPU governor -> performance"
    fi
    if [ "$BOOST_RT" = "1" ]; then
        if [ -x /system/bin/chrt ]; then
            local p
            for p in $(/system/bin/pidof audioserver 2>/dev/null) $(/system/bin/pidof audio-warm 2>/dev/null); do
                /system/bin/chrt -f -p 20 "$p" 2>/dev/null
            done
            log_msg "kernel: SCHED_FIFO prio 20 applied to audioserver/audio-warm"
        else
            log_msg "kernel: chrt unavailable"
        fi
    fi
}

restore_kernel() {
    local g
    for g in /sys/devices/system/cpu/cpufreq/policy*/scaling_governor; do
        [ -w "$g" ] && echo schedutil > "$g" 2>/dev/null
    done
    log_msg "kernel: CPU governor -> schedutil"
}

status() {
    echo "=== coloros_audio_latency_fix status ==="
    echo "KernelSU: $KSU | late-load: ${KSU_LATE_LOAD:-0} | API: $(get_p ro.build.version.sdk)"
    for p in ro.audio.flinger_standbytime_ms audio.deep_buffer.media \
             aaudio.mmap_policy aaudio.mmap_exclusive_policy aaudio.hw_burst_min_usec; do
        echo "$p = $(get_p "$p")"
    done
    if daemon_alive; then
        echo "audio-warm: RUNNING pid=$(cat "$PID_FILE")"
    else
        echo "audio-warm: STOPPED"
    fi
    echo "log: $LOG_FILE"
}

case "$1" in
    apply)
        local_noemit=""
        [ "$2" = "noemit" ] && local_noemit="noemit"
        apply_props "$local_noemit"
        if [ -z "$local_noemit" ] && [ "$PROPS_CHANGED" = "1" ]; then
            restart_audio
        fi
        apply_kernel
        start_daemon
        status
        ;;
    restart-audio)
        restart_audio
        ;;
    start)
        start_daemon
        ;;
    stop)
        stop_daemon
        ;;
    boost)
        apply_kernel
        ;;
    restore)
        restore_kernel
        ;;
    status)
        status
        ;;
    *)
        echo "usage: $0 {apply [noemit]|restart-audio|start|stop|boost|restore|status}"
        exit 1
        ;;
esac
