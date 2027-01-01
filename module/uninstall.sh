#!/system/bin/sh
# Stop daemon and remove property overrides on uninstall.
MODDIR=${0%/*}
export MODDIR
. "$MODDIR/scripts/common.sh"
load_config

"$MODDIR/scripts/tune.sh" stop
rp=$(find_resetprop)
if [ -n "$rp" ]; then
    for p in ro.audio.flinger_standbytime_ms audio.deep_buffer.media \
             aaudio.mmap_policy aaudio.mmap_exclusive_policy aaudio.hw_burst_min_usec; do
        "$rp" -d "$p" >/dev/null 2>&1
    done
    if [ -f "$EXTRA_PROPS_FILE" ]; then
        while IFS='=' read -r k v; do
            case "$k" in ''|\#*) continue ;; esac
            "$rp" -d "$k" >/dev/null 2>&1
        done < "$EXTRA_PROPS_FILE"
    fi
fi
log_msg "uninstalled"
