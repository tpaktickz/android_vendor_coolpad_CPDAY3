# Coolpad CPDAY3 — vendor partition modifications (LineageOS 18.1)

This repository documents and reproduces the changes made to the **stock
Android 11 vendor partition** of the Coolpad CPDAY3 (MT6769V/CB, mt6768) so it
can co-exist with an unofficial LineageOS 18.1 system image.

The stock vendor image itself is **not** included here (it is proprietary and
contains the device's factory calibration data). `proprietary-files.txt` lists
every file found on the stock vendor partition and can be used with an
`extract-files` workflow.

## What was changed

1. **Grown the ext4 filesystem** from 384 MiB to 512 MiB (the super partition
   has enough free space) so that extra VNDK libraries fit.
2. **Replaced `vendor_sepolicy.cil`**:
   - removed all 313 stock `(genfscon ...)` rules, because the LineageOS 18.1
     platform policy does not define the MTK-specific types they reference
     (`proc_ged`, etc.);
   - added back a single `(genfscon proc /ged ... proc_ged)` definition plus
     the minimal allow rules needed by the MTK gralloc/thermal/camera HALs.
3. **Added missing VNDK / ICU / XML libraries** to `/vendor/lib` and
   `/vendor/lib64` (see `scripts/add-vendor-libs.sh`), because the stock vendor
   HALs were built against the stock system's VNDK APEX and the LineageOS
   linker namespace does not expose those APEX paths:
   - all `android.hardware.*.so` from the stock VNDK APEX;
   - `libxml2.so`, `libandroidicu.so`, `libicuuc.so`, `libicui18n.so`,
     `libbase.so`, `libneuralnetworks.so`, `libcurl.so`, `libminijail.so`.
4. **Patched `lib/hw/audio.primary.mt6768.so`** (32-bit) so that
   `AudioALSAHardwareResourceManager::setNumSpkSupport()` does not call
   `sscanf()` on a NULL pointer when the MTK audio-param XML cannot be parsed:
   - file offset `0x1a00ec`: `6b 16 01 eb` (`bl sscanf`) -> `00 00 b0 e3`
     (`movs r0, #0`).

## Reproduce

```sh
# 1. unpack the stock super image and take vendor_a.img
lpunpack super.bin out/
# 2. run the build script (needs sudo for loop mounts)
sudo ./scripts/make-vendor.sh out/vendor_a.img vendor_libs5.img \
    /mnt/stock-system /mnt/stock-vendor
# 3. flash in fastbootd
fastboot reboot fastboot
fastboot resize-logical-partition vendor_a 524288000
fastboot flash vendor vendor_libs5.img
```

`/mnt/stock-system` must contain the stock Android 11 system image (the APEX
directories are read from `system/apex/...`), and `/mnt/stock-vendor` the stock
vendor image (used for `/vendor/etc/selinux/vendor_sepolicy.cil`).

## Note on SELinux

The LineageOS system currently boots with `androidboot.selinux=permissive`.
The stock vendor policy is not compatible with the LineageOS system policy in
split-policy mode (and the stock `precompiled_sepolicy` cannot be used because
its platform/system_ext hashes do not match), so the vendor policy is patched
as described above. Making the device enforcing is still work in progress.

## Credits

- Coolpad / MTK for the stock vendor blobs.
- LineageOS for the build system and the MT6768 common trees used as reference.

## Partition contents

`vendor/` contains the **complete modified vendor partition contents**
(1,501 files, ~386 MiB), not a filesystem image.  It is the direct result of
flashing the bring-up vendor image.  Git does not preserve SELinux xattrs, so
after checking it out run `scripts/add-vendor-libs.sh` (or set every file to
`u:object_r:vendor_file:s0`) before building an image.

---

# LineageOS 24 (Android 17) vendor changes

The same vendor partition, reworked so it can be used with the unofficial
LineageOS 24 (Android 17, SDK 37) system image on top of the 4.14 kernel.

## What changed for LOS 24

1. **Still 512 MiB ext4.** The repacked vendor image grew with the extra
   libraries below, so `flash.sh` must run
   `fastboot resize-logical-partition vendor_a 536870912` before flashing.
2. **SELinux policy is now split-compiled at boot against the LOS 24
   platform policy (mapping version 30.0), which is exactly what the stock
   vendor declares:**
   - `etc/selinux/plat_sepolicy_vers.txt` = `30.0`;
   - the stock `precompiled_sepolicy` and its four
     `*.sha256` files are **removed** so init falls back to compiling the
     split policy (LOS 24 ships `30.0.cil` under
     `/system/etc/selinux/mapping`, so the version is resolvable);
   - `etc/selinux/vendor_sepolicy.cil` is the *stock* CIL (all 313
     `(genfscon ...)` rules kept) — unlike the LOS 18.1 case they compile
     fine together with the LOS 24 platform policy.
3. **fstab rewritten for EROFS system + F2FS userdata, no AVB:**
   - `system /system erofs ro wait,slotselect,logical,first_stage_mount`
   - `userdata ... f2fs ... wait,check,formattable,quota,latemount`
     (the stock `resize`, `reservedsize=128m`, `encryptable=footer` flags are
     dropped — Android 17's libfstab rejects `encryptable`);
   - `avb` / `avb_keys` removed from the vendor / product / vbmeta_system
     entries.
4. **VNDK interface libraries copied in.** Android 17 does not ship the old
   VNDK 30 APEX, so the stock Android 11 vendor HALs would fail to link. Every
   `android.hardware.*@*.so` (and the transitive closure) that the vendor
   binaries need is copied from the stock system's
   `system/apex/com.android.vndk.current` / `com.android.neuralnetworks` into
   `/vendor/lib` and `/vendor/lib64`. `scripts/add-vendor-libs.sh` computes the
   set transitively and iterates to a fixed point; the concrete run added 57
   libraries in both 32- and 64-bit variants (radio, wifi, camera, thermal,
   bluetooth, neuralnetworks, curl, ...).
