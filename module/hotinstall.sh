#!/system/bin/sh
# Runs once after a hot install so settings take effect without a reboot.
MODDIR=${0%/*}
export MODDIR
. "$MODDIR/scripts/common.sh"
fix_perms
load_config

echo "[ColorOS-AudioLatencyFix] Applying settings immediately..."
"$MODDIR/scripts/tune.sh" apply
echo "[ColorOS-AudioLatencyFix] Done. Reboot once so system.prop is also loaded before audioserver starts."
