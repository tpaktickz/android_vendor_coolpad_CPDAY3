#!/bin/sh
# Add the VNDK/ICU/XML libraries that the stock MTK vendor HALs need but that
# the LineageOS (Android 17) linker namespace / VNDK setup does not expose.
#
# Android 17 no longer ships the old VNDK 30 APEX, so every
# android.hardware.*@*.so interface library the stock Android 11 vendor HALs
# were linked against has to be copied into the vendor partition by hand.
# The set is resolved transitively from the NEEDED entries of all vendor
# executables, so a single pass is not enough -- we iterate to a fixed point.
#
# Usage: add-vendor-libs.sh <stock-system-mount> <vendor-mount>
#   stock-system-mount: mount point of the stock system image (contains system/apex)
#   vendor-mount:       writable mount point of the vendor image
set -eu

SYS="${1:?stock system mount}"
VEN="${2:?vendor mount}"

VNDK="$SYS/system/apex/com.android.vndk.current"
NN="$SYS/system/apex/com.android.neuralnetworks"

# Emit the NEEDED shared libraries of every ELF file under $1.
needed_of() {
    for f in "$@"; do
        [ -f "$f" ] || continue
        readelf -d "$f" 2>/dev/null | sed -n 's/.*\[\(.*\)\]/\1/p'
    done
}

# Is $1 provided by vendor or by the LOS system?
provided() {
    so="$1"
    for d in "$VEN/lib" "$VEN/lib64"; do
        [ -e "$d/$so" ] && return 0
    done
    return 1
}

# Try to fetch $1 from the stock VNDK / neuralnetworks APEX into both arches.
fetch() {
    so="$1"
    got=0
    for arch in lib lib64; do
        for src in "$VNDK/$arch/$so" "$NN/$arch/$so"; do
            if [ -e "$src" ]; then
                dst="$VEN/$arch/$so"
                [ -e "$dst" ] || { cp "$src" "$dst"; echo "$dst"; }
                got=1
                break
            fi
        done
    done
    return $((1 - got))
}

# 1. Every android.hardware.* interface library from the stock VNDK APEX.
for arch in lib lib64; do
    [ -d "$VEN/$arch" ] || continue
    for apex in "$VNDK/$arch" "$NN/$arch"; do
        [ -d "$apex" ] || continue
        for f in "$apex"/android.hardware.*.so; do
            [ -e "$f" ] || continue
            dst="$VEN/$arch/$(basename "$f")"
            [ -e "$dst" ] || cp "$f" "$dst"
        done
    done
done

# 2. Explicit list the MTK audio / camera / telephony HALs dlopen indirectly.
for lib in libxml2.so libandroidicu.so libicuuc.so libicui18n.so \
           libbase.so libneuralnetworks.so libcurl.so libminijail.so \
           libwifi-system-iface.so; do
    for arch in lib lib64; do
        [ -d "$VEN/$arch" ] || continue
        for src in "$SYS/system/$arch/$lib" \
                   "$SYS/system/apex/com.android.art.release/$arch/$lib" \
                   "$SYS/system/apex/com.android.vndk.current/$arch/$lib" \
                   "$SYS/system/apex/com.android.neuralnetworks/$arch/$lib"; do
            if [ -e "$src" ] && [ ! -e "$VEN/$arch/$lib" ]; then
                cp "$src" "$VEN/$arch/$lib"
                break
            fi
        done
    done
done

# 3. Transitive closure: keep adding whatever the vendor libs / binaries still
#    need until nothing changes (max 6 rounds as a safety net).
i=0
while [ "$i" -lt 6 ]; do
    i=$((i + 1))
    missing=$(needed_of "$VEN"/lib/*.so "$VEN"/lib64/*.so \
                         "$VEN"/bin/* "$VEN"/bin/hw/* 2>/dev/null |
              sort -u)
    added=0
    for so in $missing; do
        provided "$so" && continue
        if fetch "$so"; then
            added=$((added + 1))
        fi
    done
    echo "add-vendor-libs: round $i added $added"
    [ "$added" -eq 0 ] && break
done

# 4. Label every file that does not carry a security.selinux label yet as
#    vendor_file, and normalize the mode. This covers both the copies made
#    above and anything the transitive loop pulled in with fetch().
python3 - "$VEN" <<'PY'
import os, sys
ven = sys.argv[1]
n = 0
for root, dirs, files in os.walk(ven):
    for name in files:
        p = os.path.join(root, name)
        if os.path.islink(p) or not os.path.isfile(p):
            continue
        try:
            os.getxattr(p, 'security.selinux')
            continue
        except OSError:
            pass
        os.chmod(p, 0o644)
        try:
            os.setxattr(p, 'security.selinux', b'u:object_r:vendor_file:s0\x00')
            n += 1
        except OSError:
            pass
print('add-vendor-libs: labelled %d unlabelled files' % n)
PY

# 5. Drop ro.vndk.version from default.prop. Android 17 has no
#    com.android.vndk.v30 APEX; if the property is present linkerconfig aborts
#    (no /linkerconfig/default/ld.config.txt) and every vendor HAL fails to
#    link. With it unset, linkerconfig uses the vndk-in-system model and links
#    the vendor default namespace against the system LLNDK.
if [ -f "$VEN/default.prop" ] && grep -q '^ro\.vndk\.version=' "$VEN/default.prop"; then
    sed -i '/^ro\.vndk\.version=/d' "$VEN/default.prop"
    echo "add-vendor-libs: removed ro.vndk.version from default.prop"
fi
