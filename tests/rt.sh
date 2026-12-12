#!/bin/bash
# Builds native/rt.c for this machine and tries it on a process of its own.
# Making a thread real-time takes root; without it the refusal is checked.
# Usage: rt.sh [compiler]
CC=${1:-cc}
HERE=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d /tmp/rt.XXXXXX)
trap 'kill "$P" 2>/dev/null; rm -rf "$T"' EXIT

pass=0
fail=0
ok() { pass=$((pass + 1)); }
bad() {
    fail=$((fail + 1))
    echo "  FAIL: $*"
}
expect() { if [ "$2" = "$3" ]; then ok; else bad "$1 -> '$2' (expected '$3')"; fi; }

$CC -O2 -Wall -Wextra -Werror -o "$T/rt" "$HERE/../native/rt.c" || {
    echo "rt: does not compile"
    exit 1
}

# the policy of a thread: field 41 of its stat line
policy() {
    s=$(cat "/proc/$1/stat")
    s=${s##*) }
    # shellcheck disable=SC2086
    set -- $s
    echo "${39}"
}

sleep 30 &
P=$!
"$T/rt" 2>/dev/null
expect "no arguments" "$?" "2"
"$T/rt" up "$P" 2>/dev/null
expect "an unknown word" "$?" "2"
out=$("$T/rt" on 12x 2>&1)
expect "not a number" "$?" "1"
expect "says so" "$out" "rt: 12x: not a thread id"
out=$("$T/rt" on 2147483646 2>&1)
expect "no such thread" "$?" "1"
expect "says so" "$out" "rt: 2147483646: No such process"

if [ "$(id -u)" = 0 ]; then
    "$T/rt" on "$P"
    expect "on" "$?" "0"
    expect "it is a real-time thread" "$(policy "$P")" "1"
    "$T/rt" on "$P"
    expect "on again" "$?" "0"
    # a process it starts is an ordinary one
    bash -c 'sleep 0.5; sleep 30 & wait' &
    Q=$!
    "$T/rt" on "$Q"
    sleep 1
    C=$(pgrep -P "$Q" | head -n 1)
    expect "the shell is real-time" "$(policy "$Q")" "1"
    expect "what it started is not" "$(policy "$C")" "0"
    kill "$C" "$Q" 2>/dev/null
    "$T/rt" off "$P"
    expect "off" "$?" "0"
    expect "it is an ordinary thread again" "$(policy "$P")" "0"
else
    out=$("$T/rt" on "$P" 2>&1)
    expect "without root it is refused" "$?" "1"
    expect "says why" "$out" "rt: $P: Operation not permitted"
    expect "and the thread is as it was" "$(policy "$P")" "0"
    "$T/rt" off "$P"
    expect "an ordinary thread may be made one again" "$?" "0"
fi

echo "rt: $pass passed, $fail failed"
[ "$fail" = 0 ]
