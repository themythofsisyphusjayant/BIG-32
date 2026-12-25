#!/usr/bin/env python3
"""Bootloader sector-loop check (Step 33).

Assembles the bootloader (os_programs/bootloader.s) and the
pattern program (soc2_programs/boot_pattern.s), builds a
4 MiB disk image (header + 4 MiB payload, payload word j
has value j), builds the DTB, compiles a dedicated
testbench (16 MiB RAM, 8 MiB disk), and runs it. The
bootloader must read the header, loop over 8192 payload
sectors into RAM at 0x80400000, drop to the program in
S-mode, and the program must check every payload word
after its own sector against the expected value and print
'LOK' + 'P' + fail count (8 hex) + first-mismatch offset
(8 hex, FFFFFFFF if none), then shut down via SRST.

Pass: halted==1, s0 (regs[8]) == 0, UART contains
'LOKP00000000FFFFFFFF' (marker + pass + zero fails + no
mismatch) and does NOT contain '!' (the bootloader's fail
flag). The disk load itself is NOT timed out per sector
beyond the bootloader's own 100000-cycle poll timeout.

The run takes ~45-60 min wall (mostly Icarus $readmemh of
the 1M-word disk file and ~12M sim cycles at ~30 min per
10M cycles). Run it detached and poll the log: the script
is idempotent, so a VM reboot just means re-running it.

Usage (from the big32 directory):
  python3 tools/bootload_check.py
"""
import os
import subprocess
import sys
import time

WORK = "work"
DISK = os.path.join(WORK, "bootload_disk.hex")
PROG_HEX = os.path.join(WORK, "boot_pattern.hex")
VVP = "sim/tb_bootload.vvp"


def run(cmd, **kw):
    return subprocess.run(cmd, capture_output=True, text=True, **kw)


def main():
    os.makedirs(WORK, exist_ok=True)
    r = run(["python3", "tools/soc_asm.py", "os_programs/bootloader.s",
             "soc2_hex/boot.hex"])
    if r.returncode != 0:
        print("bootload FAIL: bootloader assemble failed")
        print(r.stdout, r.stderr)
        return 1
    print(r.stdout.strip())
    r = run(["python3", "tools/soc_asm.py", "soc2_programs/boot_pattern.s",
             PROG_HEX])
    if r.returncode != 0:
        print("bootload FAIL: pattern program assemble failed")
        print(r.stdout, r.stderr)
        return 1
    print(r.stdout.strip())
    r = run(["python3", "tools/mk_bootload_disk.py",
             "--program", PROG_HEX, "--dest", "0x80400000",
             "--start", "1", "--pattern-mb", "4", "--out", DISK])
    if r.returncode != 0:
        print("bootload FAIL: disk build failed")
        print(r.stdout, r.stderr)
        return 1
    print(r.stdout.strip())
    r = run(["dtc", "-I", "dts", "-O", "dtb", "os_programs/big32.dts",
             "-o", "soc2_hex/big32.dtb"])
    if r.returncode != 0:
        print("bootload FAIL: dtc failed")
        print(r.stdout, r.stderr)
        return 1
    with open("soc2_hex/big32.dtb", "rb") as fh:
        blob = fh.read()
    with open("soc2_hex/big32.dtb.txt", "w") as fh:
        for b in blob:
            fh.write(f"{b:02x}\n")
    print(f"dtb: {len(blob)} bytes -> soc2_hex/big32.dtb")
    r = run(["iverilog", "-Ptb_soc2.TB_MEM_BYTES=16777216",
             "-Ptb_soc2.TB_DISK_BYTES=8388608",
             "-o", VVP,
             "src/big32_core_pipe.v", "src/big32_soc2.v",
             "sim/tb_soc2.v"])
    if r.returncode != 0:
        print("bootload FAIL: iverilog compile failed")
        print(r.stdout, r.stderr)
        return 1
    print(f"compiled {VVP} (16 MiB RAM, 8 MiB disk)")
    t0 = time.time()
    out = run(["vvp", VVP, "+HEX=soc2_hex/boot.hex",
               f"+DISKHEX={DISK}",
               "+DTBFILE=soc2_hex/big32.dtb.txt", "+DTBOFF=131072",
               "+MAXCYCLES=30000000", "+NOCLEAR"],
              timeout=5400)
    wall = time.time() - t0
    with open(os.path.join(WORK, "bootload_check_raw.log"), "w") as fh:
        fh.write(out.stdout)
    regs = cycles = halted = None
    uart_lines = []
    for line in out.stdout.splitlines():
        if "CYCLES:" in line:
            prefix, _, suffix = line.partition("CYCLES:")
            if prefix and not prefix.startswith("WARNING:"):
                uart_lines.append(prefix)
            cycles = int(suffix)
        elif line.startswith("HALTED:"):
            halted = int(line[7:])
        elif line.startswith("REGS:"):
            regs = [int(x) for x in line[5:].split()]
        elif line.startswith("RAM:"):
            continue
        elif "$finish called" in line:
            continue
        else:
            uart_lines.append(line)
    uart = "".join(l + "\n" for l in uart_lines)
    problems = []
    if halted != 1:
        problems.append(f"halted={halted} (cycles={cycles})")
    if regs is None or regs[8] != 0:
        problems.append(f"s0={regs[8] if regs else None} (expected 0)")
    if "LOKP00000000FFFFFFFF" not in uart:
        problems.append("UART missing 'LOKP00000000FFFFFFFF' "
                        f"(got {uart!r})")
    if "!" in uart:
        problems.append("UART contains '!' (bootloader fail flag)")
    if problems:
        print("bootload FAIL: " + "; ".join(problems))
        print(f"cycles={cycles} halted={halted} "
              f"UART:\n{uart}\nwall={wall:.0f}s")
        print("raw vvp output saved to "
              f"{os.path.join(WORK, 'bootload_check_raw.log')}")
        return 1
    print(f"bootload PASS (cycles={cycles}, s0=0, "
          f"UART has 'LOKP00000000FFFFFFFF', wall={wall:.0f}s)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
