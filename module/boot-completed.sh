#!/system/bin/sh
# Verify the warm daemon survived boot; the system may kill late_start children.
MODDIR=${0%/*}
export MODDIR
. "$MODDIR/scripts/common.sh"
fix_perms
load_config

if [ "$WARM_DAEMON" = "1" ] && ! daemon_alive; then
    log_msg "boot-completed: daemon not alive, restarting"
    "$MODDIR/scripts/tune.sh" start
fi
log_msg "boot-completed: standby=$(get_p ro.audio.flinger_standbytime_ms) deep=$(get_p audio.deep_buffer.media) mmap=$(get_p aaudio.mmap_policy)"
