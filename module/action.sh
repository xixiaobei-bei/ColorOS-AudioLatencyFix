#!/system/bin/sh
# KernelSU Manager Action button: apply + diagnostics by default.
# Optional CLI usage: action.sh {apply|diag|restart-audio|start|stop|boost|restore|status}
MODDIR=${0%/*}
export MODDIR
. "$MODDIR/scripts/common.sh"
fix_perms
load_config

case "$1" in
    apply|restart-audio|start|stop|boost|restore|status)
        "$MODDIR/scripts/tune.sh" "$1"
        ;;
    diag)
        "$MODDIR/scripts/diag.sh"
        ;;
    "")
        echo "[ColorOS-AudioLatencyFix] Applying..."
        "$MODDIR/scripts/tune.sh" apply
        echo
        echo "[ColorOS-AudioLatencyFix] Collecting diagnostics..."
        "$MODDIR/scripts/diag.sh"
        ;;
    *)
        echo "usage: $0 {apply|diag|restart-audio|start|stop|boost|restore|status}"
        exit 1
        ;;
esac
