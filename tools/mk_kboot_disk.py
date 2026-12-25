#!/usr/bin/env python3
"""Build the Step 34 bootloader disk image (BINARY, not hex text).

Disk layout (all sectors 512 bytes, total 69,240 sectors =
35,450,880 bytes):
  sector 0: BIMG header (128 words, little-endian):
    word 0: magic 0x474D4942 ("BIMG")
    word 1: payload byte length (kernel Image bytes)
    word 2: load address 0x80400000
    word 3: first payload sector 2048
    words 4..127: zero
  sectors 1..2047: rootfs.img bytes 512..1,048,575 (the ext4
    superblock lives at byte offset 1024, so the 512-byte
    header in the 1 KiB ext4 padding is invisible to ext4).
  sectors 2048..69239: kernel Image (34,402,300 bytes),
    zero-padded to a whole sector (last sector: 508 real
    bytes + 4 zero bytes).

The disk is written as a flat binary so the testbench can
load it with $fread in seconds (the equivalent hex text
would be ~80 MB and $readmemh would take ~45 min per
vvp start). The bootloader (Step 33) reads it with its
sector loop: header read (txn 0) + 67,192 payload sectors.

Usage (from the big32 directory):
  python3 tools/mk_kboot_disk.py
Writes soc2_hex/kboot_disk.bin and verifies it by reading
it back (header fields, rootfs region, kernel region,
ext4 magic at offset 1080).
"""
import hashlib
import os
import struct
import sys

ROOTFS = "rootfs/rootfs.img"
KERNEL = "kernel/linux-6.6.52/arch/riscv/boot/Image"
OUT = "soc2_hex/kboot_disk.bin"

MAGIC = 0x474D4942  # "BIMG"
DEST = 0x80400000
START_SECTOR = 2048
SECTOR = 512
ROOTFS_BYTES = 1048576  # 2048 sectors


def main():
    with open(ROOTFS, "rb") as fh:
        rootfs = fh.read()
    assert len(rootfs) == ROOTFS_BYTES, f"rootfs is {len(rootfs)} bytes"
    with open(KERNEL, "rb") as fh:
        kernel = fh.read()
    klen = len(kernel)
    nsec = (klen + SECTOR - 1) // SECTOR
    total_sectors = START_SECTOR + nsec
    total_bytes = total_sectors * SECTOR
    print(f"kernel: {klen} bytes -> {nsec} sectors")
    print(f"disk: {total_sectors} sectors = {total_bytes} bytes")

    header = struct.pack("<4I", MAGIC, klen, DEST, START_SECTOR)
    header += b"\x00" * (SECTOR - len(header))
    assert len(header) == SECTOR

    disk = bytearray(total_bytes)
    disk[0:SECTOR] = header
    disk[SECTOR:ROOTFS_BYTES] = rootfs[SECTOR:]
    disk[ROOTFS_BYTES:ROOTFS_BYTES + klen] = kernel
    # Last sector's tail (past klen) stays zero.

    with open(OUT, "wb") as fh:
        fh.write(disk)
    md5 = hashlib.md5(disk).hexdigest()
    print(f"wrote {OUT}: {len(disk)} bytes, md5 {md5}")

    # ---- verify by reading back ----
    with open(OUT, "rb") as fh:
        back = fh.read()
    assert len(back) == total_bytes
    magic, length, dest, start = struct.unpack("<4I", back[0:16])
    assert magic == MAGIC, f"magic {magic:#x}"
    assert length == klen, f"length {length}"
    assert dest == DEST, f"dest {dest:#x}"
    assert start == START_SECTOR, f"start {start}"
    assert back[SECTOR:ROOTFS_BYTES] == rootfs[SECTOR:], "rootfs region"
    assert back[ROOTFS_BYTES:ROOTFS_BYTES + klen] == kernel, "kernel region"
    assert back[ROOTFS_BYTES + klen:] == b"\x00" * (
        total_bytes - ROOTFS_BYTES - klen), "tail padding"
    ext4_magic = struct.unpack("<H", back[1080:1082])[0]
    assert ext4_magic == 0xEF53, f"ext4 magic {ext4_magic:#x}"
    khead = back[ROOTFS_BYTES:ROOTFS_BYTES + 16]
    ktail = back[ROOTFS_BYTES + klen - 16:ROOTFS_BYTES + klen]
    print(f"verified: header ok, rootfs ok, kernel ok, "
          f"ext4 magic 0xEF53 at 1080")
    print(f"kernel head bytes: {khead.hex()}")
    print(f"kernel tail bytes: {ktail.hex()}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
