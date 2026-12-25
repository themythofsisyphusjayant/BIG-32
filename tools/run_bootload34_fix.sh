#!/bin/bash
# run_bootload34_fix.sh -- Step 34 FIXED re-boot: open-ended full
# Linux boot driven by the Step 34-fixed bootloader (attempt 19). FRESH boot from cycle 0 --
# NOT a checkpoint resume. The bootloader (soc2_hex/boot.hex) is
# loaded at RAM base via +HEX and IS the M-mode firmware; it loads
# the kernel Image from the disk (soc2_hex/kboot_disk.bin, 35 MB)
# with its sector loop and drops to it in S-mode. NO +KIMGBIN --
# the testbench kernel shortcut is gone. NO +RX2FILE (no feed in
# this step; the run stops at the prompt).
# Authorization: Jayant 14 Nov ~00:17 IST ("Do everything on your
# own") -- the next item after Step 33, done to a verified
# checkpoint, then stop and report.
# Disk: soc2_hex/kboot_disk.bin (35,450,880 bytes, md5
# cc3d1b25f62527750f96b716588d3407): BIMG header sector 0
# (magic, length 34402300, dest 0x80400000, start sector 2048)
# + rootfs.img (1 MiB, superblock at 1024 untouched) +
# kernel Image at sector 2048. Built by tools/mk_kboot_disk.py.
# Testbench: sim/tb_kboot_ckpt34.vvp (tb_kboot_ckpt.v + Step 34
# changes: TB_DISK_BYTES=35450880, +DISKBIN binary load via
# $fread, +NODISKCKPT -- the 35 MB .disk dump per checkpoint is
# skipped; the disk is reloaded from the binary on every start
# and the guest never writes it, so the fresh load is identical).
# Full-config DTB (NOT skipjent):
# soc2_hex/big32_kboot_10mhz_rootfs.dtb.txt at 0x80020000.
# NO CAP: 5M segments computed dynamically as latest+5M (no
# fixed target list -- avoids the Steps 27/28 retry-loop quirk).
# 5M, not 10M: two VM reboots 13 Nov ~22:02Z and ~22:18Z killed
# the run twice mid-segment-1 (0->10M, ~11-15 min in, no
# checkpoint banked either time) -- a 10M segment needs ~20 min
# uninterrupted, longer than the reboot spacing that night. A
# 5M segment banks a checkpoint every ~11 min (incl. ~2 min
# startup), so a reboot loses at most one short segment. The
# resume overhead is small (~2 min startup per segment).
# First segment is a FRESH start (no +RESUME) to 5M; later
# segments resume from the newest complete checkpoint in
# ckpt_step34_fix/ (a NEW dir -- the ckpt_step34/ set carries the
# STALLED first boot (medeleg 0xB9FF, Oops at 0.52s) and must never
# be resumed here; old attempt-17 checkpoints have 1 MiB disks). Stops ONLY on
# the big32# prompt, Run /init, kernel panic, or HALTED: 1.
# Console-enabled, virtio-blk, Freeing, VFS/root-mount are
# milestones only, not stops. The 65,536 used-idx wrap WILL be
# crossed during the bootloader load (~46M cycles) -- see
# LINUX_BOOT.md Step 34 for the analysis; if the load fails
# there ('!'), that is the finding.
# Each segment is one explicit-cap run (never loop mode).
# Survives VM restarts only by being re-run: it always resumes
# from the newest complete checkpoint in ckpt_step34/.
# Log: kernel/boot_attempt18_bootload34.log (NEW file).
# Watermark: kernel/cont34_watermark.txt (baseline 0, updated
# per landed segment).
set -u
cd "$(dirname "$0")/.."

LOG=kernel/boot_attempt19_bootload34.log
DIR=ckpt_step34_fix
PROG=kernel/cont34_fix_progress.log
WM=kernel/cont34_fix_watermark.txt
VVP=sim/tb_kboot_ckpt34.vvp

VVP_MFLAG=""
ensure_vvp() {
    if command -v vvp >/dev/null 2>&1; then
        VVP_MFLAG=""; return 0
    fi
    if [ -x .iverilog-local/usr/bin/vvp ]; then
        export PATH="$PWD/.iverilog-local/usr/bin:$PATH"
    else
        echo "$(date -u +%FT%TZ) vvp missing (VM restart); extracting cached deb via dpkg-deb (no dpkg lock)" >> "$PROG"
        dpkg-deb -x iverilog_12.0-2build2_amd64.deb .iverilog-local >> "$PROG" 2>&1
        export PATH="$PWD/.iverilog-local/usr/bin:$PATH"
    fi
    case "$(command -v vvp)" in
        "$PWD"/.iverilog-local/*) VVP_MFLAG="-M $PWD/.iverilog-local/usr/lib/x86_64-linux-gnu/ivl" ;;
        *) VVP_MFLAG="" ;;
    esac
    if [ ! -e /usr/lib/x86_64-linux-gnu/ivl/system.vpi ] && [ -d .iverilog-local/usr/lib/x86_64-linux-gnu/ivl ]; then
        mkdir -p /usr/lib/x86_64-linux-gnu/ivl 2>/dev/null
        ln -sf "$PWD"/.iverilog-local/usr/lib/x86_64-linux-gnu/ivl/*.vpi /usr/lib/x86_64-linux-gnu/ivl/ 2>/dev/null
    fi
    command -v vvp >/dev/null 2>&1
}

latest() {
    local f best=""
    for f in "$DIR"/ckpt_*.done; do
        [ -f "$f" ] || continue
        local n="${f##*/ckpt_}"; n="${n%.done}"
        if [ -z "$best" ] || [ "$n" -gt "$best" ]; then best="$n"; fi
    done
    [ -n "$best" ] && echo "$best"
}

finished() {
    grep -a -q "Kernel panic" "$LOG" 2>/dev/null && { echo "kernel panic in log"; return 0; }
    grep -a -q "HALTED: 1" "$LOG" 2>/dev/null && { echo "HALTED: 1 in log"; return 0; }
    grep -a -q "big32# " "$LOG" 2>/dev/null && { echo "prompt in log"; return 0; }
    grep -a -q "Run /init" "$LOG" 2>/dev/null && { echo "Run /init in log"; return 0; }
    return 1
}

mkdir -p "$DIR"
touch "$LOG" "$PROG"
[ -f "$WM" ] || echo "0" > "$WM"
echo "$(date -u +%FT%TZ) bootload34_fix start; latest checkpoint: $(latest); vvp: $(ls -la --time-style=long-iso "$VVP" | awk '{print $6, $7}'); fresh boot, bootloader +HEX, DISKBIN md5 cc3d1b25..., full-config DTB, NO KIMGBIN, NODISKCKPT; OPEN-ENDED, no cap; finish = prompt / Run /init / panic / HALTED:1" >> "$PROG"

run_one() {
    local target="$1" before after
    before="$(latest)"
    ensure_vvp || { echo "$(date -u +%FT%TZ) ERROR: vvp unavailable" >> "$PROG"; exit 1; }
    if [ -z "$before" ]; then
        echo "$(date -u +%FT%TZ) segment: FRESH start 0 -> $target" >> "$PROG"
        # shellcheck disable=SC2086
        stdbuf -oL -eL vvp $VVP_MFLAG "$VVP" \
            +HEX=soc2_hex/boot.hex +DISKBIN=soc2_hex/kboot_disk.bin \
            +DTBFILE=soc2_hex/big32_kboot_10mhz_rootfs.dtb.txt +DTBOFF=131072 +NOCLEAR +NODISKCKPT \
            +CKPTDIR="$DIR" +MAXCYCLES="$target" +CKPTAT="$target" \
            >> "$LOG" 2>&1
    else
        echo "$(date -u +%FT%TZ) segment: resume $before -> $target" >> "$PROG"
        # shellcheck disable=SC2086
        stdbuf -oL -eL vvp $VVP_MFLAG "$VVP" \
            +HEX=soc2_hex/boot.hex +DISKBIN=soc2_hex/kboot_disk.bin \
            +DTBFILE=soc2_hex/big32_kboot_10mhz_rootfs.dtb.txt +DTBOFF=131072 +NOCLEAR +NODISKCKPT \
            +CKPTDIR="$DIR" +RESUME="$before" +MAXCYCLES="$target" +CKPTAT="$target" \
            >> "$LOG" 2>&1
    fi
    after="$(latest)"
    echo "$(date -u +%FT%TZ) segment done: $before -> $after" >> "$PROG"
    echo "$(date -u +%FT%TZ) latest UART lines:" >> "$PROG"
    grep -a "^\[" "$LOG" | tail -3 >> "$PROG" 2>&1
    echo "$after" > "$WM"
}

while true; do
    before="$(latest)"
    if [ -z "$before" ]; then
        target=5000000
    else
        target=$((before + 5000000))
    fi
    tries=0
    while [ "$tries" -lt 3 ]; do
        run_one "$target"
        after="$(latest)"
        if [ "$after" != "$before" ]; then break; fi
        tries=$((tries + 1))
        echo "$(date -u +%FT%TZ) no progress, retry $tries/3 for $target" >> "$PROG"
    done
    after="$(latest)"
    if [ "$after" = "$before" ]; then
        echo "$(date -u +%FT%TZ) STOP: segment $target failed 3x with no progress -- needs human look, not silent retry" >> "$PROG"
        exit 1
    fi
    if reason="$(finished)"; then
        echo "$(date -u +%FT%TZ) STOP: finish criteria met ($reason) at $after" >> "$PROG"
        exit 0
    fi
    # Otherwise: still grinding, next 10M segment. No cap.
done
