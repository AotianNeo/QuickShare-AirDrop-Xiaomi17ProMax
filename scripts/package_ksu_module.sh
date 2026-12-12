#!/usr/bin/env bash
# Assemble a flashable KernelSU / Magisk module zip from open-source build outputs
# plus user-supplied Google Pixel 10 Mosey files.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
AWDL_KO=""
WONDER_KO=""
NEARBY_FLAG=""
MOSEY_DIR=""
OUT_ZIP="quickshare-airdrop-popsicle-v1.0.0.zip"

usage() {
    cat <<EOF
Usage: $0 \\
  --awdl-ko /path/to/qca_cld3_peach_v2-awdl.ko \\
  --wonder-ko /path/to/wonder.ko \\
  --nearby-flag /path/to/nearby-flag-arm64 \\
  --mosey-dir /path/to/pixel-mosey-payload \\
  [--out quickshare-airdrop-popsicle-v1.0.0.zip]

See ksu-module/README_PAYLOAD.txt for expected layout inside --mosey-dir.
EOF
    exit 1
}

while [ $# -gt 0 ]; do
    case "$1" in
        --awdl-ko) AWDL_KO="$2"; shift 2 ;;
        --wonder-ko) WONDER_KO="$2"; shift 2 ;;
        --nearby-flag) NEARBY_FLAG="$2"; shift 2 ;;
        --mosey-dir) MOSEY_DIR="$2"; shift 2 ;;
        --out) OUT_ZIP="$2"; shift 2 ;;
        *) usage ;;
    esac
done

[ -f "$AWDL_KO" ] || { echo "Missing --awdl-ko: $AWDL_KO" >&2; usage; }
[ -f "$WONDER_KO" ] || { echo "Missing --wonder-ko: $WONDER_KO" >&2; usage; }
[ -f "$NEARBY_FLAG" ] || { echo "Missing --nearby-flag: $NEARBY_FLAG" >&2; usage; }
[ -d "$MOSEY_DIR" ] || { echo "Missing --mosey-dir: $MOSEY_DIR" >&2; usage; }

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

cp -R "$REPO_ROOT/ksu-module/." "$STAGE/"
rm -f "$STAGE/README_PAYLOAD.txt"

mkdir -p "$STAGE/modules" "$STAGE/bin" \
    "$STAGE/system/product/priv-app/MoseyApp" \
    "$STAGE/system/vendor/bin" \
    "$STAGE/system/vendor/lib64"

cp "$AWDL_KO" "$STAGE/modules/qca_cld3_peach_v2-awdl.ko"
cp "$WONDER_KO" "$STAGE/modules/wonder.ko"
cp "$NEARBY_FLAG" "$STAGE/bin/nearby-flag"
chmod 0755 "$STAGE/bin/nearby-flag" "$STAGE/service.sh" "$STAGE/uninstall.sh" "$STAGE/customize.sh"

for rel in \
    "product/priv-app/MoseyApp/base.apk" \
    "product/priv-app/MoseyApp/split_config.arm64_v8a.apk" \
    "product/priv-app/MoseyApp/split_config.xxhdpi.apk" \
    "product/priv-app/MoseyApp/split_config.en.apk" \
    "vendor/bin/mosey_server" \
    "vendor/lib64/libmosey_daemon_ffi.so"; do
    if [ ! -f "$MOSEY_DIR/$rel" ]; then
        echo "ERROR: Missing required Pixel Mosey file: $MOSEY_DIR/$rel" >&2
        exit 1
    fi
    cp "$MOSEY_DIR/$rel" "$STAGE/system/$rel"
done
chmod 0755 "$STAGE/system/vendor/bin/mosey_server"

OUT_ABS="$(cd "$(dirname "$OUT_ZIP")" && pwd)/$(basename "$OUT_ZIP")"
rm -f "$OUT_ABS"
(cd "$STAGE" && zip -r -q "$OUT_ABS" .)
echo "Created module zip: $OUT_ABS"
ls -lh "$OUT_ABS"
