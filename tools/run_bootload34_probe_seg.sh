#!/bin/bash
# run_bootload34_probe_seg.sh -- Step 34 FIX probe, SEGMENTED:
# fresh boot from cycle 0, 5M segments with checkpoints, capped at
# 70M cycles, with the fixed bootloader (medeleg 0xB9AF +
# misalign_entry emulation). Proves check_unaligned_access passes:
# expect ZERO Oops, kernel time past 1s, zero '!'. 70M: the
# bootloader load ends ~46M, the check is at ~51M (kernel time
# 0.52s), the check's own result line printed at 0.549739 in the
# 60M run; 70M gives kernel time ~1.4s, satisfying the brief's
# literal 1s criterion with margin. If the Oops recurs, STOP and
# report -- do not start the full re-boot.
# Why segmented: the single-shot probe (tools/run_bootload34_probe.sh,
# one 60M vvp invocation, checkpoint only at 60M) was killed TWICE by
# VM restarts -- 15 Nov ~19:03Z at ~3M cycles and ~21:01Z at ~51M
# (uptime 2 min at 21:03Z), losing the whole run both times; the
# second kill landed right at the check window (log 36 lines, all
# [ 0.000000], zero Oops, zero '!'). 5M segments bank a checkpoint
# every ~11 min, so a restart loses at most one short segment.
# NOTE on the verdict bug (fixed 15 Nov ~23:35Z): the original
# verdict() used `grep -c ... || echo 0` -- grep -c prints "0" AND
# exits 1 on no match, so `|| echo 0` appended a second "0" line
# and oops/bang became the two-line string "0\n0" != "0", making
# verdict() return FAIL even with zero Oops and zero '!'. The 60M
# run's "PROBE FAIL at cap 60000000" line is that script bug, NOT a
# boot failure: the log at 60M shows oops=0, bang=0, and the
# check_unaligned_access result line itself (see below). Fixed by
# using `|| true` (grep -c already printed the count).
# CAP raised 60M -> 70M at the same time: 60M landed at kernel time
# 0.55s -- the check line printed at 0.549739, but the brief's
# literal criterion is kernel time past 1s; 70M gives ~1.4s.
# Same testbench/disk/DTB as the fix runner; checkpoint dir
# ckpt_probe34/ (the dead single-shot runs wrote no checkpoints,
# so this starts FRESH 0 -> 5M). Log kernel/boot_attempt19_probe.log
# CONTINUES the file the single-shot runs wrote (their 38 lines:
# 2 + 36, zero Oops, only [ 0.000000] lines) -- the verdict greps
# the whole file, which is safe because the dead runs contribute
# nothing but 0.000000 lines.
# Exit 0 = probe PASS (60M landed, no Oops, kernel time past 1s,
# no '!'); exit 1 = probe FAIL (Oops seen, or a segment failed 3x).
set -u
cd "$(dirname "$0")/.."

LOG=kernel/boot_attempt19_probe.log
DIR=ckpt_probe34
PROG=kernel/cont34_probe_progress.log
WM=kernel/cont34_probe_watermark.txt
VVP=sim/tb_kboot_ckpt34.vvp
CAP=70000000
SEG=5000000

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

# Probe verdict from the log so far. Prints PASS/FAIL + evidence.
verdict() {
    local oops bang maxt
    oops=$(grep -a -c "Oops" "$LOG" 2>/dev/null || true)
    bang=$(grep -a -c "!" "$LOG" 2>/dev/null || true)
    maxt=$(grep -a -oE "\[[ ]*[0-9]+\.[0-9]+\]" "$LOG" 2>/dev/null | tr -d '[] ' | sort -t. -k1,1n -k2,2n | tail -1)
    [ -z "$maxt" ] && maxt="none"
    echo "oops=$oops bang=$bang max_kernel_time=$maxt"
    if [ "$oops" != "0" ]; then return 1; fi
    if [ "$bang" != "0" ]; then return 1; fi
    # max kernel time past 1s: integer part >= 1
    local intpart="${maxt%%.*}"
    case "$intpart" in ''|*[!0-9]*) return 1;; esac
    [ "$intpart" -ge 1 ]
}

mkdir -p "$DIR"
touch "$LOG" "$PROG"
[ -f "$WM" ] || echo "0" > "$WM"
echo "$(date -u +%FT%TZ) probe_seg start; latest checkpoint: $(latest); fixed bootloader +HEX, DISKBIN md5 cc3d1b25..., full-config DTB, NO KIMGBIN; 5M segments, CAP $CAP; pass = no Oops, kernel time past 1s, no '!'" >> "$PROG"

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
    echo "$(date -u +%FT%TZ) segment done: $before -> $after; $(verdict)" >> "$PROG"
    echo "$(date -u +%FT%TZ) latest UART lines:" >> "$PROG"
    grep -a "^\[" "$LOG" | tail -3 >> "$PROG" 2>&1
    echo "$after" > "$WM"
}

while true; do
    before="$(latest)"
    if [ -z "$before" ]; then
        target=$SEG
    else
        target=$((before + SEG))
    fi
    if [ "$target" -gt "$CAP" ]; then target=$CAP; fi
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
    if grep -a -q "Oops" "$LOG" 2>/dev/null; then
        echo "$(date -u +%FT%TZ) PROBE FAIL: Oops in log at $after; $(verdict)" >> "$PROG"
        exit 1
    fi
    if [ "$after" -ge "$CAP" ]; then
        if v=$(verdict); then
            echo "$(date -u +%FT%TZ) PROBE PASS at $after: $v" >> "$PROG"
            exit 0
        else
            echo "$(date -u +%FT%TZ) PROBE FAIL at cap $after: $v" >> "$PROG"
            exit 1
        fi
    fi
done
