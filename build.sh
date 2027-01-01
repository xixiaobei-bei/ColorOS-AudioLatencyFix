#!/bin/sh
# Build audio-warm (arm64) in a temporary staging directory and package the
# KernelSU module ZIP. The source tree never contains compiled binaries.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
MODULE="$ROOT/module"
OUT_DIR="$ROOT/dist"
STAGE="$OUT_DIR/.stage"

die() { echo "ERROR: $*" >&2; exit 1; }

find_ndk() {
    for cand in "${ANDROID_NDK_HOME:-}" "${ANDROID_NDK_ROOT:-}" "${NDK_ROOT:-}" \
                "$HOME/android-ndk" "$HOME/ndk" /opt/android-ndk; do
        [ -n "$cand" ] && [ -d "$cand/toolchains/llvm/prebuilt" ] && { echo "$cand"; return 0; }
    done
    return 1
}

NDK=$(find_ndk) || die "Android NDK not found; set ANDROID_NDK_HOME"
CLANG=$(ls "$NDK"/toolchains/llvm/prebuilt/*/bin/aarch64-linux-android28-clang 2>/dev/null | head -n 1)
STRIP=$(ls "$NDK"/toolchains/llvm/prebuilt/*/bin/aarch64-linux-android-strip 2>/dev/null | head -n 1)
[ -n "$CLANG" ] && [ -x "$CLANG" ] || die "aarch64-linux-android28-clang not found under $NDK"

# Stage a clean copy of the module sources; remove any stale build output.
rm -rf "$STAGE"
mkdir -p "$STAGE"
cp -R "$MODULE"/. "$STAGE"/
mkdir -p "$STAGE/bin"

trap 'rm -rf "$STAGE"' EXIT INT TERM

echo "[1/3] Compiling audio-warm into staging dir..."
"$CLANG" -O2 -Wall -Wextra -fPIE -pie \
    -o "$STAGE/bin/audio-warm" "$ROOT/src/audio_warm.c" -laaudio -llog
if [ -n "$STRIP" ] && [ -x "$STRIP" ]; then
    "$STRIP" --strip-unneeded "$STAGE/bin/audio-warm"
fi

echo "[2/3] Setting permissions..."
chmod 0755 "$STAGE/bin/audio-warm" "$STAGE"/*.sh "$STAGE"/scripts/*.sh
chmod 0644 "$STAGE"/module.prop "$STAGE"/system.prop \
    "$STAGE"/config/user.conf "$STAGE"/config/extra.props

echo "[3/3] Packaging..."
VERSION=$(sed -n 's/^version=//p' "$MODULE/module.prop" | head -n 1)
mkdir -p "$OUT_DIR"
ZIP="$OUT_DIR/ColorOS-AudioLatencyFix-${VERSION}.zip"
rm -f "$ZIP"
if command -v python3 >/dev/null 2>&1; then
    # Explicit Unix modes so files copied via Windows/DrvFs still package cleanly.
    python3 - "$STAGE" "$ZIP" <<'PY'
import os, stat, sys, zipfile
src, dst = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(dst, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
    for root, _, files in os.walk(src):
        for name in sorted(files):
            full = os.path.join(root, name)
            arc = os.path.relpath(full, src).replace(os.sep, "/")
            mode = 0o755 if arc.endswith(".sh") or arc.startswith("bin/") else 0o644
            zi = zipfile.ZipInfo(arc, date_time=(2027, 1, 1, 15, 0, 0))
            zi.compress_type = zipfile.ZIP_DEFLATED
            zi.create_system = 3
            zi.external_attr = (stat.S_IFREG | mode) << 16
            z.writestr(zi, open(full, "rb").read())
PY
else
    ( cd "$STAGE" && zip -q -r -9 "$ZIP" . )
fi
echo "Done: $ZIP"
