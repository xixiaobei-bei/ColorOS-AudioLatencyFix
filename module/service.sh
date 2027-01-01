#!/system/bin/sh
# Non-blocking late_start service stage.
MODDIR=${0%/*}
export MODDIR
. "$MODDIR/scripts/common.sh"
fix_perms
load_config

log_msg "=== service.sh start (KSU=$KSU late_load=${KSU_LATE_LOAD:-0} api=$(get_p ro.build.version.sdk)) ==="
"$MODDIR/scripts/tune.sh" apply
