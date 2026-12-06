#!/bin/sh
# Add the VNDK/ICU/XML libraries that the stock MTK vendor HALs need but that
# the LineageOS linker namespace does not expose.
#
# Usage: add-vendor-libs.sh <stock-system-mount> <vendor-mount>
#   stock-system-mount: mount point of the stock system image (contains system/apex)
#   vendor-mount:       writable mount point of the vendor image
set -eu

SYS="${1:?stock system mount}"
VEN="${2:?vendor mount}"

for arch in lib lib64; do
    dst="$VEN/$arch"
    [ -d "$dst" ] || continue

    # 1. Every android.hardware.* library from the stock VNDK APEX.
    for apex in "$SYS"/system/apex/com.android.vndk.current/"$arch" \
                "$SYS"/system/apex/com.android.neuralnetworks/"$arch"; do
        [ -d "$apex" ] || continue
        for f in "$apex"/android.hardware.*.so; do
            [ -e "$f" ] || continue
            cp -n "$f" "$dst/"
        done
    done

    # 2. Explicit list of libraries the MTK audio/camera/telephony HALs load.
    for lib in libxml2.so libandroidicu.so libicuuc.so libicui18n.so \
               libbase.so libneuralnetworks.so libcurl.so libminijail.so; do
        for src in "$SYS"/system/"$arch"/"$lib" \
                   "$SYS"/system/apex/com.android.art.release/"$arch"/"$lib" \
                   "$SYS"/system/apex/com.android.vndk.current/"$arch"/"$lib"; do
            if [ -e "$src" ]; then
                cp -n "$src" "$dst/"
                break
            fi
        done
    done
done

# 3. Label everything we added as vendor_file and fix the mode.
python3 - "$VEN" <<'PY'
import os, sys
ven = sys.argv[1]
for root, dirs, files in os.walk(ven):
    for name in files:
        p = os.path.join(root, name)
        try:
            st = os.lstat(p)
        except OSError:
            continue
        if not os.path.isfile(p) or os.path.islink(p):
            continue
        os.chmod(p, 0o644)
        try:
            os.setxattr(p, 'security.selinux', b'u:object_r:vendor_file:s0\x00')
        except OSError:
            pass
PY
