CLASH_DIR="/data/adb/modules/ClashRoot"
CLASH_BIN="$CLASH_DIR/clash"
CLASH_RUNNING="$CLASH_DIR/running"
CMD="$1"

log() {
    echo "[$(date '+%F %T')] $*"
}
start_clash() {
    log "start_clash"
    setsid "$CLASH_BIN" -d "$CLASH_DIR" >/dev/null 2>&1 &
    touch "$CLASH_RUNNING"
}

kill_clash() {
    log "kill_clash"
    killall clash
    while pidof clash >/dev/null 2>&1; do
        sleep 0.1
    done
    rm -f "$CLASH_RUNNING"
}


if [ "$CMD" = "start" ]; then
    log "CMD=start"
    kill_clash
    start_clash
    echo "启动完毕"

elif [ "$CMD" = "kill" ]; then
    log "CMD=kill"
    kill_clash
    echo "停止完毕"

elif [ "$CMD" = "test" ]; then
    log "CMD=test"
    "$CLASH_BIN" -t -d "$CLASH_DIR"

elif [ "$CMD" = "check" ]; then
    log "CMD=check"
    eval "ps -p \$(pidof clash) -o pid,ppid,%cpu,%mem,cmd; cat /proc/\$(pidof clash)/status"

else
    log "system start"
    if [ -f "$CLASH_RUNNING" ]; then
        log "文件存在"
        kill_clash
        start_clash
    fi
    log "启动完毕"
fi
