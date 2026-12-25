#!/bin/bash
# step32_watch.sh -- Step 32 watcher for the 530M->540M lead-in re-test run.
# Polls every 600s. Relaunches the runner (setsid nohup) if it is dead
# and the run is unfinished. Exits with a summary when the 540M
# checkpoint lands or a failure criterion appears (kernel panic /
# HALTED: 1). There is NO cap beyond 540M and NO checkpoint-count
# finish: the 540M checkpoint IS the finish. Survives nothing by
# itself: a VM restart kills this watcher too; the hourly watcher cron
# (watermark kernel/cont_lead_cmds_watermark.txt) is the backstop.
# Never pushes anything.
set -u
cd "$(dirname "$0")/.."
LOG=kernel/boot_attempt17_lead_cmds.log
PROG=kernel/cont_lead_cmds_progress.log
WLOG=kernel/cont_lead_cmds_watcher.log

log() { echo "$(date -u +%FT%TZ) $*" >> "$WLOG"; }

latest_done() {
    local f best=""
    for f in ckpt_lead_run/ckpt_*.done; do
        [ -f "$f" ] || continue
        local n="${f##*/ckpt_}"; n="${n%.done}"
        if [ -z "$best" ] || [ "$n" -gt "$best" ]; then best="$n"; fi
    done
    echo "$best"
}

finished() {
    [ -f ckpt_lead_run/ckpt_540000000.done ] && return 0
    grep -a -q "Kernel panic" "$LOG" 2>/dev/null && return 0
    grep -a -q "HALTED: 1" "$LOG" 2>/dev/null && return 0
    return 1
}

log "WATCHER start; latest done: $(latest_done)"
while true; do
    sleep 600
    if finished; then
        log "WATCHER: finish criterion met -- finished"
        break
    fi
    if ! pgrep -f "run_lead_cmds" >/dev/null && ! pgrep -f "tb_kboot_ckpt" >/dev/null; then
        log "WATCHER: runner dead and unfinished -- relaunching"
        setsid nohup ./tools/run_lead_cmds.sh >> /tmp/lead_cmds_runner.out 2>&1 < /dev/null &
        sleep 10
        if pgrep -f "run_lead_cmds" >/dev/null; then
            log "WATCHER: relaunch OK"
        else
            log "WATCHER: relaunch FAILED -- will retry next poll"
        fi
    else
        log "WATCHER: alive, latest done: $(latest_done)"
    fi
done

echo "=== STEP32 WATCHER FINAL ==="
date -u +%FT%TZ
echo "--- checkpoints ---"
ls -l ckpt_lead_run/ckpt_*.done
echo "--- greps (panic / HALTED:1 / hello / ls-root / cat-hello / uname / pwd / done / unknown) ---"
grep -a -c "Kernel panic" "$LOG" 2>/dev/null
grep -a -c "HALTED: 1" "$LOG" 2>/dev/null
grep -a -c "hello" "$LOG" 2>/dev/null
grep -a -c "Hello from the big32 root filesystem" "$LOG" 2>/dev/null
grep -a -c "cannot open directory" "$LOG" 2>/dev/null
grep -a -c "unknown command" "$LOG" 2>/dev/null
echo "--- CYCLES footers ---"
grep -a "CYCLES:" "$LOG" 2>/dev/null | tail -5
echo "--- UART (non-timestamp lines, the shell I/O) ---"
grep -a -v "^\[" "$LOG" 2>/dev/null | tail -40
echo "--- progress tail ---"
tail -n 25 "$PROG"
echo "--- watcher log ---"
cat "$WLOG"
