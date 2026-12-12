#!/bin/sh

DATA_DIR=${DATA_DIR:-/data}
LOCK_FILE="$DATA_DIR/.lock"

CONTAINER_ID=$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')

exec 9>"$LOCK_FILE"

current=""
cleanup() {
    [ -n "$current" ] && rm -f "$current"
    exit 0
}
trap cleanup TERM INT

seq_num=0
while :; do
    seq_num=$((seq_num + 1))

    flock 9
    i=1
    while :; do
        case $i in
            ?)  name=00$i ;;
            ??) name=0$i ;;
            *)  name=$i ;;
        esac
        [ -e "$DATA_DIR/$name" ] || break
        i=$((i + 1))
    done
    current="$DATA_DIR/$name"
    printf '%s\n%s\n' "$CONTAINER_ID" "$seq_num" > "$current"
    flock -u 9

    sleep 1 &
    wait $!

    rm -f "$current"
    current=""

    sleep 1 &
    wait $!
done
