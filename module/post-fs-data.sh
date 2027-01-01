#!/system/bin/sh
# Blocking stage (<=10s): NEVER call setprop here, only resetprop -n.
MODDIR=${0%/*}
export MODDIR
. "$MODDIR/scripts/common.sh"
fix_perms
load_config

rp=$(find_resetprop)
if [ -n "$rp" ]; then
    "$rp" -n ro.audio.flinger_standbytime_ms "$STANDBY_MS" >/dev/null 2>&1
fi
log_msg "post-fs-data: standby=$STANDBY_MS (noemit)"
