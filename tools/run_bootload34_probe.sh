#!/bin/bash
# run_bootload34_probe.sh -- Step 34 FIX probe: ONE fresh boot from
# cycle 0 to 60M cycles with the fixed bootloader (medeleg 0xB9AF +
# misalign_entry emulation). Proves check_unaligned_access passes:
# expect ZERO Oops, kernel time past 1s, zero '!'. 60M, not 100M:
# the bootloader load ends ~46M, the check is at ~51M (kernel time
# 0.52s), so 60M gives kernel time ~1.4s -- past the 1s criterion
# with margin, at ~2.4h instead of ~4h at kboot pacing (~2.4 min/M).
# If the Oops recurs, STOP and report -- do not start the full re-boot.
# Log: kernel/boot_attempt19_probe.log (NEW file).
# Progress: kernel/cont34_probe_progress.log.
# Checkpoints: ckpt_probe34/ (probe-only dir, never resumed).
# Disk/DTB unchanged: soc2_hex/kboot_disk.bin, full-config DTB.
# One explicit-cap run, never loop mode. Exits 0 after 100M lands.
set -u
cd "$(dirname "$0")/.."

LOG=kernel/boot_attempt19_probe.log
DIR=ckpt_probe34
PROG=kernel/cont34_probe_progress.log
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

mkdir -p "$DIR"
touch "$LOG" "$PROG"
echo "$(date -u +%FT%TZ) probe start; fixed bootloader +HEX, DISKBIN md5 cc3d1b25..., full-config DTB, NO KIMGBIN; FRESH 0 -> 60000000; pass = no Oops, kernel time past 1s, no '!'" >> "$PROG"
ensure_vvp || { echo "$(date -u +%FT%TZ) ERROR: vvp unavailable" >> "$PROG"; exit 1; }
# shellcheck disable=SC2086
stdbuf -oL -eL vvp $VVP_MFLAG "$VVP" \
    +HEX=soc2_hex/boot.hex +DISKBIN=soc2_hex/kboot_disk.bin \
    +DTBFILE=soc2_hex/big32_kboot_10mhz_rootfs.dtb.txt +DTBOFF=131072 +NOCLEAR +NODISKCKPT \
    +CKPTDIR="$DIR" +MAXCYCLES=60000000 +CKPTAT=60000000 \
    >> "$LOG" 2>&1
echo "$(date -u +%FT%TZ) probe done; latest checkpoint:" >> "$PROG"
ls "$DIR"/ckpt_*.done 2>/dev/null | tail -1 >> "$PROG"
echo "$(date -u +%FT%TZ) probe greps: Oops=$(grep -a -c Oops "$LOG" 2>/dev/null) panic=$(grep -a -c 'Kernel panic' "$LOG" 2>/dev/null) bang=$(grep -a -c '!' "$LOG" 2>/dev/null)" >> "$PROG"
grep -a "^\[" "$LOG" | tail -5 >> "$PROG" 2>&1
exit 0
