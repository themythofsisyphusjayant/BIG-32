#!/bin/bash
# step34_fix2_watch.sh -- Step 34 attempt-20 watcher
# Fresh Linux boot from cycle 0, CAP 500M originally, 5M segments, to
# the prompt. CAP REACHED healthy 23 Nov; extension to CAP 600M
# launched 24 Dec 2026 (Jayant's approval), resuming from 500M.
# Polls every 600s. Relaunches the runner (setsid nohup) if it is
# dead and the run is unfinished. Exits with a summary when a finish
# criterion appears (kernel panic / HALTED: 1 / big32# prompt /
# Run /init) OR when the runner stops on CAP REACHED (a deliberate
# stop, not a failure -- do NOT relaunch on cap). Milestones
# (console-enabled, virtio-blk, Freeing, VFS/root-mount) are not
# stops. There is NO checkpoint-count finish: a new checkpoint
# alone never ends the watch. Survives nothing by itself: a VM
# restart kills this watcher too; the hourly watcher cron
# (watermark kernel/cont34_fix2_watermark.txt) is the backstop.
# Never pushes anything.
set -u
cd "$(dirname "$0")/.."
LOG=kernel/boot_attempt20_bootload34.log
PROG=kernel/cont34_fix2_progress.log
WLOG=kernel/cont34_fix2_watcher.log
DIR=ckpt_step34_fix2

log() { echo "$(date -u +%FT%TZ) $*" >> "$WLOG"; }

latest_done() {
    local f best=""
    for f in "$DIR"/ckpt_*.done; do
        [ -f "$f" ] || continue
        local n="${f##*/ckpt_}"; n="${n%.done}"
        if [ -z "$best" ] || [ "$n" -gt "$best" ]; then best="$n"; fi
    done
    echo "$best"
}

finished() {
    grep -a -q "Kernel panic" "$LOG" 2>/dev/null && return 0
    grep -a -q "HALTED: 1" "$LOG" 2>/dev/null && return 0
    grep -a -q "big32# " "$LOG" 2>/dev/null && return 0
    grep -a -q "Run /init" "$LOG" 2>/dev/null && return 0
    return 1
}

capped() {
    # Scoped to the 600M extension cap: the progress log still holds
    # the old 23 Nov "CAP REACHED at 500000000" line, which must not
    # stop the watcher during the extension (bit 24 Dec 12:56 IST).
    grep -a -q "CAP REACHED at 600000000" "$PROG" 2>/dev/null && return 0
    return 1
}

log "WATCHER start; latest done: $(latest_done)"
while true; do
    sleep 600
    if finished; then
        log "WATCHER: finish criterion in log -- finished"
        break
    fi
    if capped; then
        log "WATCHER: runner stopped on CAP REACHED -- deliberate stop, not relaunching"
        break
    fi
    if ! pgrep -f "run_bootload34_fix2" >/dev/null && ! pgrep -f "tb_kboot_ckpt34" >/dev/null; then
        log "WATCHER: runner dead and unfinished -- relaunching"
        setsid nohup ./tools/run_bootload34_fix2.sh >> /tmp/bootload34_fix2_runner.out 2>&1 < /dev/null &
        sleep 10
        if pgrep -f "run_bootload34_fix2" >/dev/null; then
            log "WATCHER: relaunch OK"
        else
            log "WATCHER: relaunch FAILED -- will retry next poll"
        fi
    else
        log "WATCHER: alive, latest done: $(latest_done)"
    fi
done

echo "=== STEP34 FIX2 WATCHER FINAL ==="
date -u +%FT%TZ
echo "--- checkpoints ---"
ls -l "$DIR"/ckpt_*.done 2>/dev/null
echo "--- greps (panic / HALTED:1 / prompt / Run-init / Freeing / root-mount / console / virtio / cap) ---"
grep -a -c "Kernel panic" "$LOG" 2>/dev/null
grep -a -c "HALTED: 1" "$LOG" 2>/dev/null
grep -a -c "big32# " "$LOG" 2>/dev/null
grep -a -c "Run /init" "$LOG" 2>/dev/null
grep -a -c "Freeing unused kernel image" "$LOG" 2>/dev/null
grep -a -c "VFS: Mounted root" "$LOG" 2>/dev/null
grep -a -c "console \[ttyS0\] enabled" "$LOG" 2>/dev/null
grep -a -c "virtio_blk" "$LOG" 2>/dev/null
grep -a -c "CAP REACHED" "$PROG" 2>/dev/null
grep -a -c "GUARD:" "$PROG" 2>/dev/null
echo "--- CYCLES footers ---"
grep -a "CYCLES:" "$LOG" 2>/dev/null | tail -5
echo "--- kernel-timestamp lines ---"
grep -a -c "^\[" "$LOG" 2>/dev/null
grep -a "^\[" "$LOG" 2>/dev/null | tail -10
echo "--- progress tail ---"
tail -n 25 "$PROG"
echo "--- watcher log ---"
cat "$WLOG"
