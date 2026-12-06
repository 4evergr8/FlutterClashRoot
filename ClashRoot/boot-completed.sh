CLASH_DIR="/data/adb/modules/ClashRoot"
CLASH_BIN="$CLASH_DIR/clash"
CLASH_RUNNING="$CLASH_DIR/running"
CLASH_LOG="$CLASH_DIR/clash.log"
CMD="$1"

start_clash() {
    : > "$CLASH_LOG"
    setsid "$CLASH_BIN" -d "$CLASH_DIR" >> "$CLASH_LOG" 2>&1 &
    touch "$CLASH_RUNNING"
}

kill_clash() {
    killall clash
    while pidof clash >/dev/null 2>&1; do
        sleep 0.1
    done
    rm -f "$CLASH_RUNNING"
}


if [ "$CMD" = "start" ]; then
    kill_clash
    start_clash
    echo "启动完毕"

elif [ "$CMD" = "kill" ]; then
    kill_clash
    echo "停止完毕"

elif [ "$CMD" = "test" ]; then
    "$CLASH_BIN" -t -d "$CLASH_DIR"

elif [ "$CMD" = "check" ]; then
    eval "ps -p \$(pidof clash) -o pid,ppid,%cpu,%mem,cmd; cat /proc/\$(pidof clash)/status"

else
    if [ -f "$CLASH_RUNNING" ]; then
        kill_clash
        start_clash
    fi
fi
