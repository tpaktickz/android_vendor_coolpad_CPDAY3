#!/bin/sh
# Build a LineageOS-compatible vendor image from the stock CPDAY3 vendor image.
#
# Usage: make-vendor.sh <stock-vendor.img> <output.img> <stock-system-mount> <stock-vendor-mount>
set -eu

STOCK_VENDOR="${1:?stock vendor image}"
OUT="${2:?output image}"
SYS="${3:?stock system mount}"
VEN_SRC="${4:?stock vendor mount}"

HERE=$(cd "$(dirname "$0")" && pwd)
WORK=$(mktemp -d)
RAW="$WORK/vendor.raw"
MNT="$WORK/vendor"

cleanup() {
    umount "$MNT" 2>/dev/null || true
    rm -rf "$WORK"
}
trap cleanup EXIT

cp "$STOCK_VENDOR" "$RAW"
e2fsck -f -y "$RAW"
resize2fs "$RAW" 512M

mkdir -p "$MNT"
mount -o loop,rw "$RAW" "$MNT"

# 1. Replace the vendor policy with the genfscon-stripped version.
cp "$HERE/patches/vendor_sepolicy.cil" "$MNT/etc/selinux/vendor_sepolicy.cil"

# 2. Add the missing VNDK/ICU/XML libraries.
sh "$HERE/scripts/add-vendor-libs.sh" "$SYS" "$MNT"

# 3. Patch the 32-bit audio HAL.
python3 "$HERE/scripts/patch-audio-primary.py" "$MNT/lib/hw/audio.primary.mt6768.so"

sync
umount "$MNT"

img2simg "$RAW" "$OUT"
echo "wrote $OUT"
