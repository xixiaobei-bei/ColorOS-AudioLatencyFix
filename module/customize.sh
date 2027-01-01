#!/system/bin/sh
# KernelSU installer script (sourced by update-binary, do NOT call exit).
# KernelSU exposes the staging path as MODPATH; MODDIR is used by boot scripts.
MODDIR=${MODPATH:-${MODDIR:-}}

if [ "$ARCH" != "arm64" ]; then
    abort "coloros_audio_latency_fix: arm64 only (detected: $ARCH)"
fi
if [ "$API" -lt 28 ]; then
    abort "coloros_audio_latency_fix: requires Android 9+ / API 28+ (detected: $API)"
fi

MOD_VER=$(grep '^version=' "$MODDIR/module.prop" 2>/dev/null | cut -d= -f2-)
ui_print "- ColorOS-AudioLatencyFix ${MOD_VER:-v1.2.0}"
ui_print "- Platform: $ARCH / API $API / ${KSU_VER:-KernelSU}"

if [ -n "$MODDIR" ] && [ -d "$MODDIR" ]; then
    set_perm_recursive "$MODDIR" 0 0 0755 0644
    set_perm "$MODDIR/bin/audio-warm" 0 0 0755 u:object_r:system_file:s0
    for s in "$MODDIR"/*.sh "$MODDIR"/scripts/*.sh; do
        [ -f "$s" ] && set_perm "$s" 0 0 0755 u:object_r:system_file:s0
    done
    # Fallback in case the installer strips ZIP mode bits
    chmod 0755 "$MODDIR"/*.sh "$MODDIR"/scripts/*.sh "$MODDIR/bin/audio-warm" 2>/dev/null
fi

# Apply immediately without reboot; system.prop also takes effect on next boot
# before audioserver starts.
export MODULE_HOT_INSTALL_REQUEST=true
export MODULE_HOT_RUN_SCRIPT=hotinstall.sh
ui_print "- Hot-install enabled: applying now, reboot recommended once"
