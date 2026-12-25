#!/bin/bash
# run_bootload34_fix2.sh -- Step 34 attempt 20: full Linux boot driven
# by the FIXED bootloader + FIXED RTL + rebuilt kernel (JH7110 drivers
# cut). FRESH boot from cycle 0 -- NOT a checkpoint resume.
#
# What changed since attempt 19 (all applied + verified 18 Nov 2026,
# Jayant: "Apply both parts and run the probe"):
#   Part A (RTL + bootloader):
#     - src/big32_soc2.v:850: V_IDLE trigger now 16-bit compare
#       (v_last_avail[15:0] != v_avail_idx) -- kills the phantom-chain
#       runaway past the 65,536 used-idx wrap.
#     - src/big32_soc2.v:1144: Status=0 device reset also clears
#       v_avail_idx (was the only reset path that did not).
#     - os_programs/bootloader.s:122-124: quiesce before handoff --
#       Status=0 to 0x10001070, QueueReady=0 to 0x10001044.
#     - soc2_hex/boot.hex rebuilt from the fixed bootloader
#       (8,109 bytes, md5 887706961f78c14a99ffbba9878fd13c).
#   Part B (kernel): kernel/linux-6.6.52/.config has ZERO JH7110
#     entries =y (PLL/SYS/AON/STG/ISP/pinctrl/reset/PHY all off).
#     Kernel rebuilt 18 Nov 18:09 (Image 34,401,148 bytes, md5
#     f5ffba034a00fc8618c76955f25cf9e8). Disk rebuilt 18:10
#     (soc2_hex/kboot_disk.bin 35,449,856 bytes, md5
#     32e7e58bd68f4c3fa769d88da2e929d3; BIMG header: length
#     34,401,148, dest 0x80400000, start sector 2048; payload md5
#     verified == Image md5; ext4 magic 0xEF53 at 1080).
#     DTB unchanged (full-config, bootargs include initcall_debug).
#   Sim: sim/tb_kboot_ckpt34.vvp recompiled 18 Nov 18:15 from the
#     fixed RTL with TB_DISK_BYTES=35449856 (exact new disk size;
#     confirmed from the binary's .param record).
#   Gates (18 Nov, on these exact artifacts): bootload_check.py
#     PASS (cycles=15557657, s0=0, 'LOKP00000000FFFFFFFF',
#     wall=1576s; work/step34_fix2_bootload_check.log); boot_check.py
#     re-run 21 Nov against a freshly recompiled sim/tb_soc2.vvp
#     (see work/step34_fix2_boot_check.log).
#
# Probe: 5M segments, CAP 500M cycles originally (kernel time ~50s
# -- past the 450M stall point of attempt 19). CAP REACHED healthy
# 23 Nov 2026 (bfq at kernel 40.385s, nothing after it yet); Jayant
# approved extending on 24 Dec -- CAP now 600M, resuming from the
# banked 500M checkpoint to chase the prompt. If the
# PASS lines (serial8250/ttyS0, virtio/[vda], PMU, VFS root, Run
# /init) appear before 500M, the run does NOT stop -- only the
# finish criteria below stop it, and the parent extends CAP_CYCLES
# to continue to the prompt from the newest checkpoint.
# Finish criteria (only these stop the run): "big32# " prompt,
# "Run /init", "Kernel panic", "HALTED: 1", or CAP reached.
# Empty-checkpoint guard (attempt 19 hit this 3x at 510M/590M/755M):
# after each segment the new checkpoint set is verified (all five
# files present and non-empty); a torn set is quarantined to
# work/ckpt_<N>M_empty_fix2/ and the segment retried from the
# previous complete checkpoint (max 3 tries, then STOP exit 1).
# Survives VM restarts only by being re-run: it always resumes
# from the newest VERIFIED checkpoint in ckpt_step34_fix2/.
# NEVER resume ckpt_step34/ (stalled first boot) or
# ckpt_step34_fix/ (stalled attempt 19) -- both are evidence.
# Log: kernel/boot_attempt20_bootload34.log (NEW file).
# Watermark: kernel/cont34_fix2_watermark.txt (baseline 0).
# No push, no README/MEMORY.md edit, no cron edit. The parent
# launches this from its own session -- worker-session launches
# die when the worker's session ends.
set -u
cd "$(dirname "$0")/.."

LOG=kernel/boot_attempt20_bootload34.log
DIR=ckpt_step34_fix2
PROG=kernel/cont34_fix2_progress.log
WM=kernel/cont34_fix2_watermark.txt
VVP=sim/tb_kboot_ckpt34.vvp
CAP_CYCLES=600000000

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

# verify_ckpt N: the checkpoint set for cycle N must have all five
# files present and non-empty. On failure, quarantine the torn set
# to work/ckpt_<N>M_empty_fix2/ and return 1.
verify_ckpt() {
    local n="$1" f ok=1
    for f in "$DIR/ckpt_${n}.done" "$DIR/ckpt_${n}.hdr" "$DIR/ckpt_${n}.pix" "$DIR/ckpt_${n}.ram" "$DIR/ckpt_${n}.vram"; do
        if [ ! -s "$f" ]; then ok=0; break; fi
    done
    if [ "$ok" -eq 1 ]; then return 0; fi
    local q="work/ckpt_$((n / 1000000))M_empty_fix2"
    mkdir -p "$q"
    echo "$(date -u +%FT%TZ) GUARD: checkpoint $n torn (missing/empty file) -- quarantining to $q" >> "$PROG"
    for f in "$DIR/ckpt_${n}".*; do
        [ -e "$f" ] && mv "$f" "$q/" 2>/dev/null
    done
    return 1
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
echo "$(date -u +%FT%TZ) bootload34_fix2 start (attempt 20); latest checkpoint: $(latest); vvp: $(ls -la --time-style=long-iso "$VVP" | awk '{print $6, $7}'); fresh boot, fixed bootloader +HEX (md5 88770696...), DISKBIN md5 32e7e58b..., Image 34401148 bytes, full-config DTB (initcall_debug), NO KIMGBIN, NODISKCKPT; CAP $CAP_CYCLES, 5M segments, empty-ckpt guard ON; finish = prompt / Run /init / panic / HALTED:1 / CAP" >> "$PROG"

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
    if [ -n "$after" ] && [ "$after" != "$before" ]; then
        if verify_ckpt "$after"; then
            echo "$after" > "$WM"
        else
            after="$before"
        fi
    fi
    echo "$(date -u +%FT%TZ) segment done: $before -> $after" >> "$PROG"
    echo "$(date -u +%FT%TZ) latest UART lines:" >> "$PROG"
    grep -a "^\[" "$LOG" | tail -3 >> "$PROG" 2>&1
}

while true; do
    before="$(latest)"
    if [ -z "$before" ]; then
        target=5000000
    else
        target=$((before + 5000000))
    fi
    if [ "$target" -gt "$CAP_CYCLES" ]; then
        echo "$(date -u +%FT%TZ) CAP REACHED at $before (cap $CAP_CYCLES) -- run healthy so far; extend CAP_CYCLES to continue to the prompt" >> "$PROG"
        exit 0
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
    # Otherwise: still grinding, next 5M segment (cap-checked above).
done
