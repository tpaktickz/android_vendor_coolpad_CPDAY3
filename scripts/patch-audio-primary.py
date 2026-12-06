#!/usr/bin/env python3
"""Patch audio.primary.mt6768.so so setNumSpkSupport() skips sscanf(NULL).

The MTK audio HAL calls sscanf() on the result of a custom-parameter lookup.
When the lookup fails the pointer is NULL and the 32-bit audio HAL crashes in
strlen()/vsscanf().  Replacing the `bl sscanf` with `movs r0, #0` makes the
call a no-op and keeps the default speaker count (1).

File offset 0x1a00ec corresponds to vaddr 0x1a10ec (the .text segment is mapped
with a 0x1000 offset in this ELF).
"""
import sys

OFFSET = 0x1A00EC
OLD = bytes.fromhex("6b1601eb")  # bl sscanf
NEW = bytes.fromhex("0000b0e3")  # movs r0, #0

def main(path):
    with open(path, "r+b") as f:
        f.seek(OFFSET)
        cur = f.read(4)
        if cur == NEW:
            print("already patched")
            return
        if cur != OLD:
            raise SystemExit("unexpected bytes at 0x%x: %s" % (OFFSET, cur.hex()))
        f.seek(OFFSET)
        f.write(NEW)
    print("patched", path)

if __name__ == "__main__":
    main(sys.argv[1])
