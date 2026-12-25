#!/usr/bin/env python3
"""Build a bootloader disk image (Step 33).

Disk layout (all sectors 512 bytes):
  sector 0: image header (128 words):
    word 0: magic 0x474D4942 ("BIMG")
    word 1: payload byte length (header excluded)
    word 2: load address (RAM, 512-aligned)
    word 3: first payload sector
    words 4..127: zero (reserved)
  sectors 1..: payload, padded with zeros to a whole sector.

The payload is a program (assembled .hex words) followed by
an optional pattern: payload word j has value j (j = word
index from the load base). The pattern is what the Step 33
test program (soc2_programs/boot_pattern.s) checks word by
word after the bootloader loads it.

Two uses:
  - pattern test: program = boot_pattern.s, --pattern-mb 4,
    dest 0x80400000, start 1 -> 4 MiB payload, 8192 sectors.
  - boot_check regression: program = boot_kernel.s, no
    pattern, dest 0x80010000, start 1 -> 1 payload sector.

Usage:
  python3 tools/mk_bootload_disk.py --program <prog.hex>
      --dest 0x80400000 --start 1 [--pattern-mb 4]
      --out <disk.hex>
"""
import argparse
import sys

MAGIC = 0x474D4942  # "BIMG"
SECTOR_WORDS = 128  # 512 bytes / 4


def read_hex_words(path):
    words = []
    with open(path) as fh:
        for line in fh:
            line = line.strip()
            if line:
                words.append(int(line, 16))
    return words


def build_disk(program_words, dest, start, pattern_mb):
    """Return the disk image as a list of 32-bit words."""
    if dest & 511:
        raise SystemExit(f"dest {dest:#x} is not sector-aligned")
    if start < 1:
        raise SystemExit("start sector must be >= 1 (payload follows header)")
    if len(program_words) > SECTOR_WORDS:
        raise SystemExit(f"program is {len(program_words)} words, "
                         f"must fit in one {SECTOR_WORDS}-word sector")
    payload = list(program_words)
    payload += [0] * (SECTOR_WORDS - len(payload))
    if pattern_mb:
        total_words = pattern_mb * 1024 * 1024 // 4
        if total_words <= SECTOR_WORDS:
            raise SystemExit("pattern size must exceed one sector")
        # Payload word j has value j, starting after the program
        # sector (j = 128..total_words-1).
        payload += list(range(SECTOR_WORDS, total_words))
    length = len(payload) * 4
    header = [MAGIC, length, dest, start] + [0] * (SECTOR_WORDS - 4)
    return header + payload


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--program", required=True,
                    help="assembled program .hex (one word per line)")
    ap.add_argument("--dest", required=True,
                    help="load address, e.g. 0x80400000")
    ap.add_argument("--start", type=int, default=1,
                    help="first payload sector (default 1)")
    ap.add_argument("--pattern-mb", type=int, default=0,
                    help="pattern payload size in MiB (0 = program only)")
    ap.add_argument("--out", required=True, help="output disk .hex")
    args = ap.parse_args()
    program = read_hex_words(args.program)
    disk = build_disk(program, int(args.dest, 0), args.start,
                      args.pattern_mb)
    with open(args.out, "w") as fh:
        for w in disk:
            fh.write(f"{w:08x}\n")
    nsectors = len(disk) // SECTOR_WORDS
    print(f"disk: {len(disk)} words, {nsectors} sectors "
          f"({len(disk) * 4} bytes), payload "
          f"{(len(disk) - SECTOR_WORDS) * 4} bytes "
          f"-> {args.out}")


if __name__ == "__main__":
    main()
