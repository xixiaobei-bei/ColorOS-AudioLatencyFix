#!/system/bin/sh
# Dump everything relevant to audio cold-start / latency diagnosis.
MODDIR=${0%/*}/..
export MODDIR
. "$MODDIR/scripts/common.sh"
load_config

{
    echo "========== coloros_audio_latency_fix diagnostics =========="
    date
    echo "--- device ---"
    uname -a
    get_p ro.build.fingerprint
    get_p ro.product.model
    echo "release=$(get_p ro.build.version.release) sdk=$(get_p ro.build.version.sdk)"
    echo "KSU=$KSU KSU_VER=${KSU_VER:-?} KSU_LATE_LOAD=${KSU_LATE_LOAD:-0}"

    echo
    echo "--- target props ---"
    for p in ro.audio.flinger_standbytime_ms audio.deep_buffer.media \
             aaudio.mmap_policy aaudio.mmap_exclusive_policy aaudio.hw_burst_min_usec; do
        echo "$p = $(get_p "$p")"
    done

    echo
    echo "--- all audio / OEM sound props ---"
    /system/bin/getprop | grep -iE 'audio|aaudio|sound|dolby|dirac|oreality|oplus|color|speaker|hifi' | sort

    echo
    echo "--- warm daemon ---"
    if daemon_alive; then
        echo "RUNNING pid=$(cat "$PID_FILE")"
        ps -A -o PID,PPID,USER,RSZ,NAME 2>/dev/null | grep audio-warm
    else
        echo "STOPPED"
    fi
    echo "--- module log (tail 60) ---"
    tail -n 60 "$LOG_FILE" 2>/dev/null

    echo
    echo "--- logcat audio-warm (tail 60) ---"
    logcat -d -b main -s audio-warm:V 2>/dev/null | tail -n 60

    echo
    echo "--- ALSA / sound sysfs ---"
    cat /proc/asound/cards 2>/dev/null
    cat /proc/asound/pcm 2>/dev/null
    ls -l /dev/snd/ 2>/dev/null
    ls -l /sys/class/sound/ 2>/dev/null

    echo
    echo "--- qcom ADSP / audio subsystem nodes (if any) ---"
    ls -l /sys/kernel/debug/msm_subsys/ 2>/dev/null
    cat /sys/kernel/debug/msm_subsys/adsp 2>/dev/null
    ls -l /sys/class/regulator/ 2>/dev/null | grep -iE 'audio|adsp|codec|spkr' | head -30

    echo
    echo "--- dumpsys media.audio_policy ---"
    dumpsys media.audio_policy 2>/dev/null | head -n 220

    echo
    echo "--- dumpsys media.audio_flinger ---"
    dumpsys media.audio_flinger 2>/dev/null | head -n 220

    echo
    echo "--- audio policy xml (vendor) ---"
    cat /vendor/etc/audio_policy_configuration.xml 2>/dev/null | grep -iE 'mixPort|profile|flag|MMAP|deep|low' | head -n 120

    echo
    echo "--- audio effects xml ---"
    cat /vendor/etc/audio_effects.xml 2>/dev/null | head -n 100
    cat /system/etc/audio_effects.xml 2>/dev/null | head -n 100

    echo
    echo "--- foreground app ---"
    dumpsys activity activities 2>/dev/null | grep -m3 -i 'mResumedActivity\|topResumedActivity'
    echo "========== END =========="
} > "$DIAG_FILE" 2>&1

echo "Diagnostics written to: $DIAG_FILE"
echo "Key properties:"
for p in ro.audio.flinger_standbytime_ms audio.deep_buffer.media \
         aaudio.mmap_policy aaudio.mmap_exclusive_policy aaudio.hw_burst_min_usec; do
    echo "  $p = $(get_p "$p")"
done
if daemon_alive; then
    echo "audio-warm: RUNNING pid=$(cat "$PID_FILE")"
else
    echo "audio-warm: STOPPED"
fi
