#!/bin/bash
# Runs the module's scripts against a made-up phone. Usage: run.sh <shell command>
# Everything lives in a temporary directory; nothing real is touched.
SHELL_CMD=${1:-sh}
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../module" && pwd)
T=$(mktemp -d /tmp/dejank.XXXXXX)
trap 'rm -rf "$T"' EXIT

export DATA=$T/data RUN=$T/run PROC=$T/proc VM=$T/vm SYSMOD=$T/sysmod CG=$T/cg
export HW=$T/vendor/bin/hw PERF_DIRS=$T/vendor/etc/perf HINT_SCRIPT=$T/vendor/bin/init.qti.display_boot.sh HINT_POLL=0.05 HINT_WAIT=40
BUILDPROP=$T/vendor/build.prop
export STOCK_FILES="$BUILDPROP $HINT_SCRIPT"
export RMDIR="rm -rf" KILL=$T/bin/kill9 NAP=0 WATCH_FAST=0 WATCH_ROUNDS=2 WATCH_ONCE=1 BOOT_RECLAIM_AFTER=0 KV_HOLD=0 SOFT_AFTER=0 FREE= BACK= REVIVE=0 T
KO=$T/mod/kmod/kgsl_nowait-android16-6.12.ko
KVKO=$T/mod/kmod/kvmalloc_nowait-android16-6.12.ko
HOOK="ffffffc008123450 T __traceiter_android_vh_adjust_kvmalloc_flags"
COMPOSER=vendor.qti.hardware.display.composer-service
HINT_PROP=vendor.display.enable_perf_hint_large_comp_cycle
ADDR=ffffffc07e322f20

# ---------------------------------------------------------- the phone
phone() {
    # a watcher from the case before may still be on its way out
    rm -rf "$T/mod" "$DATA" "$RUN" "$PROC" "$VM" "$SYSMOD" "$CG" "$T/bin" "$T/pids" "$T/calls" 2>/dev/null || {
        sleep 0.5
        rm -rf "$T/mod" "$DATA" "$RUN" "$PROC" "$VM" "$SYSMOD" "$CG" "$T/bin" "$T/pids" "$T/calls"
    }
    rm -rf "$T/vendor" "$T/props"
    rm -f "$T/dumpsys.out" "$T/insmod.fail" "$T/rt.fail"
    mkdir -p "$T/mod/bin" "$T/vendor" "$T/mod/kmod" "$PROC/sys/kernel/random" "$VM" "$SYSMOD/msm_kgsl" "$CG/apps/uid_10056/pid_100" "$T/bin" "$T/pids"
    cp "$SRC"/*.sh "$SRC"/module.prop "$T/mod/"
    : >"$KO"
    : >"$KVKO"
    # Qualcomm's display service, running since boot; the script that set its
    # request on during boot, for each chip as on the Fold8; and the perf
    # service's configuration of that request: switched off for this chip
    mkdir -p "$HW" "$PERF_DIRS" "$T/props"
    : >"$HW/$COMPOSER"
    : >"$HW/vendor.qti.hardware.display.allocator-service"
    echo "ro.vendor.qti.soc_name=canoe" >"$BUILDPROP"
    {
        echo 'case "$target" in'
        echo '    "canoe")'
        echo "        setprop $HINT_PROP 1"
        echo '        ;;'
        echo '    "sun")'
        echo "        setprop $HINT_PROP 1"
        echo '        ;;'
        echo 'esac'
    } >"$HINT_SCRIPT"
    echo stopped >"$T/props/init.svc.qti_display_boot"
    echo canoe >"$T/props/ro.board.platform"
    perf_cfg false "canoe,alor"
    # the program that sets threads real-time: here it writes the policy into
    # their stat lines
    cat >"$T/mod/bin/rt" <<'RT'
#!/bin/sh
echo "rt $*" >>"$T/calls"
if [ -f "$T/rt.fail" ]; then
    echo "rt: $2: Operation not permitted" >&2
    exit 1
fi
w=$1
shift
case $w in on) v=1 ;; *) v=0 ;; esac
for t in "$@"; do
    for f in "$PROC"/*/task/"$t"/stat; do
        [ -f "$f" ] && "$T/bin/policy" "$f" "$v"
    done
done
exit 0
RT
    chmod +x "$T/mod/bin/rt"
    : >"$T/calls"
    echo "6.12.58-android16-6-abc-4k" >"$T/uname"
    echo 2 >"$T/kgsl.value"
    echo "11111111-aaaa" >"$PROC/sys/kernel/random/boot_id"
    echo 2 >"$PROC/sys/kernel/kptr_restrict"
    printf '%s\n' "ffffffc000000010 T schedule" "$HOOK" \
        "ffffffc07e300000 b kgsl_pool_retry_min_order_x	[other]" \
        "$ADDR b kgsl_pool_retry_min_order	[msm_kgsl]" >"$PROC/kallsyms"
    echo "1000.50 900.00" >"$PROC/uptime"
    printf '%s\n' "MemTotal:       11351040 kB" "MemFree:          383000 kB" >"$PROC/meminfo"
    echo 73 >"$VM/watermark_scale_factor"
    echo "memory" >"$CG/cgroup.controllers"
    : >"$CG/cgroup.subtree_control"
    : >"$CG/cgroup.procs"
    : >"$CG/apps/uid_10056/pid_100/cgroup.procs"
    printf '%s\n' "priority=0 preferredOrder=0 match=0x108000 specificIndex=-1 isDefault=true" \
        "com.example.home/.Launcher" >"$T/home.out"

    cat >"$T/bin/uname" <<'EOF'
#!/bin/sh
cat "$T/uname"
EOF
    cat >"$T/bin/insmod" <<'EOF'
#!/bin/sh
echo "insmod $*" >>"$T/calls"
[ -f "$T/insmod.fail" ] && echo "insmod: failed to load: Exec format error" >&2 && exit 1
case $1 in
*/kvmalloc_nowait-*)
    # what the script noted before it let the hook in
    [ -f "$DATA/kvmalloc.trying" ] && echo "noted $(cat "$DATA/kvmalloc.trying")" >>"$T/calls"
    p=$SYSMOD/kvmalloc_nowait/parameters
    /bin/mkdir -p "$p"
    echo 2 >"$SYSMOD/kvmalloc_nowait/version"
    echo 1 >"$p/enabled"
    echo 12 >"$p/seen"
    echo 9 >"$p/changed"
    exit 0
    ;;
esac
p=$SYSMOD/kgsl_nowait/parameters
/bin/mkdir -p "$p"
cat "$T/kgsl.value" >"$p/saved"
echo 0 >"$p/now"
echo 1 >"$p/enabled"
EOF
    cat >"$T/bin/rmmod" <<'EOF'
#!/bin/sh
echo "rmmod $*" >>"$T/calls"
rm -rf "$SYSMOD/$1"
EOF
    cat >"$T/bin/pidof" <<'EOF'
#!/bin/sh
cat "$T/pids/$1" 2>/dev/null
EOF
    # Android starts a killed app again: here, at once and with the next pid
    cat >"$T/bin/kill9" <<'EOF'
#!/bin/sh
shift
for pid in "$@"; do
    echo "kill $pid" >>"$T/calls"
    "$T/bin/gone" "$pid"
    for f in "$T"/pids/*; do
        [ "$(cat "$f")" = "$pid" ] || continue
        new=$((pid + 1))
        echo "$new" >"$f"
        /bin/mkdir -p "$PROC/$new"
        echo "$new (app) S 1 0 0 0 -1 0 0 0 0 0 0 0 0 0 20 0 1 0 99990 0 0" >"$PROC/$new/stat"
        echo "0::/apps/uid_10056/pid_$new" >"$PROC/$new/cgroup"
        /bin/mkdir -p "$PROC/$new/task/$new"
        echo app >"$PROC/$new/task/$new/comm"
        echo "$new (app) S" >"$PROC/$new/task/$new/stat"
        "$T/bin/policy" "$PROC/$new/task/$new/stat" 0
    done
done
EOF
    # the kernel takes a process that ended off the list of its group
    cat >"$T/bin/gone" <<'EOF'
#!/bin/sh
find "$CG" -name cgroup.procs | while read -r f; do
    grep -qx "$1" "$f" || continue
    grep -vx "$1" "$f" >"$f.tmp"
    cat "$f.tmp" >"$f"
    rm -f "$f.tmp"
done
EOF
    cat >"$T/bin/cmd" <<'EOF'
#!/bin/sh
echo "cmd $*" >>"$T/calls"
cat "$T/home.out" 2>/dev/null
EOF
    # the kernel fills a new memory group with its files
    cat >"$T/bin/mkdir" <<'EOF'
#!/bin/sh
/bin/mkdir "$@" || exit 1
for d in "$@"; do
    case $d in "$CG"/*)
        echo 0 >"$d/memory.min"
        echo max >"$d/memory.swap.max"
        echo 656683008 >"$d/memory.current"
        echo 0 >"$d/memory.swap.current"
        printf '%s\n' "anon 300000000" "file 356683008" "shmem 0" "file_mapped 356683008" >"$d/memory.stat"
        : >"$d/cgroup.procs"
        ;;
    esac
done
EOF
    # a property that was set reads what it was set to; any other reads 1, but
    # Android's own switch, which is not there until it is set
    cat >"$T/bin/getprop" <<'EOF'
#!/bin/sh
if [ -f "$T/props/$1" ]; then cat "$T/props/$1"; else case $1 in sys.use_fifo_ui) ;; *) echo 1 ;; esac; fi
EOF
    cat >"$T/bin/setprop" <<'EOF'
#!/bin/sh
echo "setprop $*" >>"$T/calls"
/bin/mkdir -p "$T/props"
echo "$2" >"$T/props/$1"
EOF
    cat >"$T/bin/resetprop" <<'EOF'
#!/bin/sh
echo "resetprop $*" >>"$T/calls"
[ "$1" = -n ] || exit 1
/bin/mkdir -p "$T/props"
echo "$3" >"$T/props/$2"
EOF
    cat >"$T/bin/am" <<'EOF'
#!/bin/sh
echo "am $*" >>"$T/calls"
EOF
    # policy <stat file> <0|1>: a thread's stat line with that policy (field 41)
    cat >"$T/bin/policy" <<'EOF'
#!/bin/sh
read -r l <"$1"
head=${l%%) *}
echo "$head) S 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 $2 0 0" >"$1"
EOF
    printf '#!/bin/sh\nexit 0\n' >"$T/bin/sync"
    printf '#!/bin/sh\ncat "$T/dumpsys.out" 2>/dev/null\nexit 0\n' >"$T/bin/dumpsys"
    # the process list: pid and name
    cat >"$T/bin/ps" <<'EOF'
#!/bin/sh
echo "PID NAME"
for f in "$T"/pids/*; do
    [ -f "$f" ] && echo "$(cat "$f") ${f##*/}"
done
EOF
    printf '#!/bin/sh\nexit 0\n' >"$T/bin/pm"
    chmod +x "$T"/bin/*
    # busybox ash runs its own mkdir, pidof, insmod... before it looks at PATH,
    # so the stand-ins are also given to the script as functions
    for f in "$T"/bin/*; do
        n=${f##*/}
        case $n in kill9 | gone | policy) ;; *) echo "$n() { \"$f\" \"\$@\"; }" ;; esac
    done >"$T/prelude.sh"
    native "$COMPOSER" 30
}

# perf_cfg <Enable> [Target]: the perf service's configuration of the display
# service's request, laid out over two lines as on the Fold8
perf_cfg() {
    {
        echo '<BoostConfigs><PerfBoost>'
        echo '        <Config'
        if [ -n "$2" ]; then
            echo "                Id=\"0x00001097\" Type=\"0\" Enable=\"$1\" Timeout=\"5000\" Target=\"$2\" Fps=\"120\""
        else
            echo "                Id=\"0x00001097\" Type=\"0\" Enable=\"$1\" Timeout=\"5000\" Fps=\"120\""
        fi
        echo '                Resources="0x40800000, 1500, 0x42804000, 5" />'
        echo '        <Config Id="0x00001098" Enable="true" Resources="0x40800000, 500" />'
        echo '</PerfBoost></BoostConfigs>'
    } >"$PERF_DIRS/perfboostsconfig.xml"
}

# app <name> <pid> <started at, in hundredths of a second since boot>. One of
# that name that ran before has ended.
app() {
    [ -f "$T/pids/$1" ] && "$T/bin/gone" "$(cat "$T/pids/$1")"
    echo "$2" >"$T/pids/$1"
    mkdir -p "$PROC/$2"
    echo "$2 (app) S 1 0 0 0 -1 0 0 0 0 0 0 0 0 0 20 0 1 0 $3 0 0" >"$PROC/$2/stat"
    echo "0::/apps/uid_10056/pid_$2" >"$PROC/$2/cgroup"
    thread "$2" "$2" app
}

# thread <pid> <tid> <name> [policy]: a thread of that process
thread() {
    mkdir -p "$PROC/$1/task/$2"
    echo "$3" >"$PROC/$1/task/$2/comm"
    echo "$2 ($3) S" >"$PROC/$1/task/$2/stat"
    "$T/bin/policy" "$PROC/$1/task/$2/stat" "${4:-0}"
}

# native <name> <pid>: a system process that has run since boot, in Android's own group
native() {
    app "$1" "$2" 300
    mkdir -p "$CG/system/uid_1000/pid_$2"
    : >"$CG/system/uid_1000/pid_$2/cgroup.procs"
    echo "0::/system/uid_1000/pid_$2" >"$PROC/$2/cgroup"
}

# policy_of <pid> <tid>
policy_of() {
    l=$(cat "$PROC/$1/task/$2/stat")
    l=${l##*) }
    # shellcheck disable=SC2086
    set -- $l
    echo "${39}"
}

ctl() {
    PATH="$T/bin:$PATH" $SHELL_CMD -c '. "$T/prelude.sh"; . "$0"' "$T/mod/dejank.sh" "$@"
    rc=$?
    # switching something on leaves a watcher behind; here it does two rounds
    # and goes, and the checks wait for that so they never read a file it is writing
    case "$1 $3" in "set 1" | "apply "* | "resume "*) sleep 0.4 ;; esac
    return $rc
}

pass=0
fail=0
ok() { pass=$((pass + 1)); }
bad() {
    fail=$((fail + 1))
    echo "  FAIL: $*"
}
expect() { if [ "$2" = "$3" ]; then ok; else bad "$1 -> '$2' (expected '$3')"; fi; }
has() { if printf '%s\n' "$2" | grep -qxF -- "$3"; then ok; else bad "$1 -> missing '$3'"; fi; }
called() { if grep -qxF -- "$2" "$T/calls"; then ok; else bad "$1 -> not called: $2"; fi; }
not_called() { if grep -q -- "^$2" "$T/calls"; then bad "$1 -> called: $2"; else ok; fi; }
logged() { if grep -q -- "$2" "$DATA/log" 2>/dev/null; then ok; else bad "$1 -> not in the log: $2"; fi; }

# ---------------------------------------------------------- a fresh phone
phone
S=$(ctl status)
has "api" "$S" "api=9"
has "version" "$S" "version=$(sed -n 's/^version=//p' "$SRC/module.prop")"
has "build" "$S" "build=$(sed -n 's/^versionCode=//p' "$SRC/module.prop")"
has "everything is wanted by default" "$S" "gpu=1"
has "real-time threads too" "$S" "rt=1"
has "and the display service's request" "$S" "hint=1"
has "which is not applied yet" "$S" "hint_state=off"
has "the hook into kvmalloc is not" "$S" "kvmalloc=0"
has "and is off" "$S" "kvmalloc_state=off"
has "gpu not applied yet" "$S" "gpu_state=off"
has "real-time threads not applied yet" "$S" "rt_state=off"
has "not paused" "$S" "paused=0"
if printf '%s\n' "$S" | grep -q '^reserve\|^shaderc\|^fifo\|_min_kb\|keep_cap'; then bad "a switch that is gone is still reported"; else ok; fi
[ ! -e "$DATA/conf" ] && ok || bad "status saves nothing"

# ---------------------------------------------------------- gpu
expect "gpu on" "$(ctl set gpu 1)" "ok=1"
called "the module for this kernel, with the address of the driver's own variable" "insmod $KO addr=0x$ADDR"
expect "kptr_restrict is put back" "$(cat "$PROC/sys/kernel/kptr_restrict")" "2"
expect "the address is remembered for this boot" "$(cat "$RUN/gpu.addr")" "$ADDR"
S=$(ctl status)
has "gpu is on" "$S" "gpu_state=on"
has "what the driver had" "$S" "gpu_was=2"
logged "gpu on is logged" "gpu: on, the driver had 2"

expect "gpu off" "$(ctl set gpu 0)" "ok=1"
called "the module is unloaded" "rmmod kgsl_nowait"
S=$(ctl status)
has "gpu is off" "$S" "gpu_state=off"
has "off is remembered" "$S" "gpu=0"
expect "the switch is saved" "$(grep '^GPU=' "$DATA/conf")" "GPU=0"

phone
echo "6.6.30-android15-8-xyz" >"$T/uname"
S=$(ctl status)
has "no build for another kernel series" "$S" "gpu_state=na"
has "says why" "$S" "gpu_why=kernel"
has "and which series it is" "$S" "gpu_series=android15-6.6"
expect "cannot be switched on there" "$(ctl set gpu 1)" "error=failed"
not_called "nothing is loaded" "insmod"
: >"$T/mod/kmod/kgsl_nowait-android15-6.6.ko"
expect "with a build for that series it can" "$(ctl set gpu 1)" "ok=1"
called "and that build is the one loaded" "insmod $T/mod/kmod/kgsl_nowait-android15-6.6.ko addr=0x$ADDR"

phone
echo "4.19.113-perf+" >"$T/uname"
S=$(ctl status)
has "a kernel outside the series" "$S" "gpu_why=kernel"
has "has no series" "$S" "gpu_series="

phone
rm -rf "$SYSMOD/msm_kgsl"
S=$(ctl status)
has "no Adreno driver" "$S" "gpu_state=na"
has "says why" "$S" "gpu_why=driver"

phone
printf '%s\n' "ffffffc07e300000 b kgsl_pool_retry_min_order_x	[other]" \
    "ffffffc07e300008 b kgsl_pool_retry_min_order	[other]" >"$PROC/kallsyms"
S=$(ctl status)
has "a driver without the number has nothing to fix" "$S" "gpu_state=na"
has "says so" "$S" "gpu_why=setting"
expect "and cannot be switched on" "$(ctl set gpu 1)" "error=failed"
not_called "nothing is loaded without the address" "insmod"
expect "the symbol list is read once per boot" "$(cat "$RUN/gpu.addr")" "none"

phone
printf '%s\n' "0000000000000000 b kgsl_pool_retry_min_order	[msm_kgsl]" >"$PROC/kallsyms"
expect "a hidden address is no address" "$(ctl set gpu 1)" "error=failed"
not_called "nothing is loaded with address 0" "insmod"
[ ! -e "$RUN/gpu.addr" ] && ok || bad "a hidden address is remembered as none"

phone
: >"$T/insmod.fail"
expect "the kernel refuses the module" "$(ctl set gpu 1)" "error=failed"
S=$(ctl status)
has "refusal is an error" "$S" "gpu_state=err"
has "the error is insmod" "$S" "gpu_why=insmod"
logged "the kernel's reason is logged" "insmod failed: insmod: failed to load: Exec format error"
rm -f "$T/insmod.fail"
expect "a later try works" "$(ctl set gpu 1)" "ok=1"
has "and clears the error" "$(ctl status)" "gpu_state=on"

# ---------------------------------------------------------- the watcher's own life
not_logged() { if grep -q -- "$2" "$DATA/log" 2>/dev/null; then bad "$1 -> in the log: $2"; else ok; fi; }

# it leaves the group of whoever started it, or it is frozen and killed with that app
phone
ctl set ui 1 >/dev/null
sleep 0.3
mkdir -p "$T/free" && : >"$T/free/cgroup.procs"
mkdir -p "$T/back/cpuset/system-background" "$T/back/blkio" && : >"$T/back/cpuset/cgroup.procs"
: >"$T/back/cpuset/system-background/cgroup.procs" && : >"$T/back/blkio/cgroup.procs"
FREE="$T/free $T/nowhere" BACK="$T/back/cpuset $T/back/blkio $T/nowhere" ctl watch keep
[ -s "$T/free/cgroup.procs" ] && ok || bad "the watcher stayed where it was started"
[ -s "$T/back/cpuset/system-background/cgroup.procs" ] && [ ! -s "$T/back/cpuset/cgroup.procs" ] && ok || bad "the watcher kept the CPU share of the app on the screen"
[ -s "$T/back/blkio/cgroup.procs" ] && ok || bad "without a background group, the top of the hierarchy is the place"
logged "its start is logged" "watcher: started"
has "without a look-out, a watcher that has ended is only reported" "$(ctl status)" "watcher=0"

# gone: whoever looks next starts it again
phone
ctl set ui 1 >/dev/null
sleep 0.3
echo 999999 >"$RUN/watch.token"
: >"$DATA/log"
S=$(REVIVE=1 ctl status)
logged "a watcher that is gone is started again" "watcher: was gone, started again"
has "and counts as running" "$S" "watcher=1"
sleep 0.3

# there: left alone
phone
ctl set ui 1 >/dev/null
sleep 0.3
mkdir -p "$PROC/4242" && printf 'sh\0/x/dejank.sh\0watch\0keep\0' >"$PROC/4242/cmdline"
echo 4242 >"$RUN/watch.token"
: >"$DATA/log"
S=$(REVIVE=1 ctl status)
has "a watcher that is there counts as running" "$S" "watcher=1"
not_logged "and is not started twice" "watcher:"
# the number of a process that is something else by now
printf 'sleep\020\0' >"$PROC/4242/cmdline"
REVIVE=1 ctl status >/dev/null
logged "another process under its number is not the watcher" "watcher: was gone, started again"
sleep 0.3

# on its way: not taken for gone, unless it never arrived
phone
ctl set ui 1 >/dev/null
sleep 0.3
echo "start 990" >"$RUN/watch.token"
: >"$DATA/log"
S=$(REVIVE=1 ctl status)
has "a watcher just started counts as running" "$S" "watcher=1"
not_logged "and is given time" "watcher:"
echo "start 900" >"$RUN/watch.token"
REVIVE=1 ctl status >/dev/null
logged "one that never arrived is started again" "watcher: was gone, started again"
sleep 0.3

# nothing to watch, or paused: no watcher
phone
mkdir -p "$DATA" && : >"$DATA/log"
has "nothing kept, no watcher" "$(REVIVE=1 ctl status)" "watcher=0"
not_logged "and none is started" "watcher:"
phone
ctl set ui 1 >/dev/null
sleep 0.3
echo 999999 >"$RUN/watch.token"
: >"$DATA/paused"
: >"$DATA/log"
has "paused, no watcher" "$(REVIVE=1 ctl status)" "watcher=0"
not_logged "and none is started while paused" "watcher:"

# ---------------------------------------------------------- kvmalloc
phone
expect "kvmalloc on" "$(ctl set kvmalloc 1)" "ok=1"
called "the module for this kernel" "insmod $KVKO"
called "the boot and the second are noted before the hook goes in" "noted 11111111-aaaa 1000"
[ ! -e "$DATA/kvmalloc.trying" ] && ok || bad "the note stays although the hook held"
S=$(ctl status)
has "kvmalloc is on" "$S" "kvmalloc_state=on"
has "wanted" "$S" "kvmalloc=1"
has "requests of more than a page" "$S" "kvmalloc_seen=12"
has "first attempts that lost the wait" "$S" "kvmalloc_changed=9"
has "the gpu switch is another one" "$S" "gpu_state=off"
logged "kvmalloc on is logged" "kvmalloc: on"
expect "the switch is saved" "$(grep '^KVMALLOC=' "$DATA/conf")" "KVMALLOC=1"
expect "kvmalloc off" "$(ctl set kvmalloc 0)" "ok=1"
called "the module is unloaded" "rmmod kvmalloc_nowait"
S=$(ctl status)
has "kvmalloc is off" "$S" "kvmalloc_state=off"
has "off is remembered" "$S" "kvmalloc=0"
has "no numbers without the module" "$S" "kvmalloc_changed="
logged "what it did is logged" "kvmalloc: off, 9 requests did not wait"

phone
ctl set gpu 1 >/dev/null
ctl set kvmalloc 1 >/dev/null
ctl set gpu 0 >/dev/null
S=$(ctl status)
has "switching the gpu fix off leaves the hook" "$S" "kvmalloc_state=on"
has "and takes its own module out" "$S" "gpu_state=off"

phone
echo "6.18.3-android17-2-abc-4k" >"$T/uname"
: >"$T/mod/kmod/kvmalloc_nowait-android17-6.18.ko"
S=$(ctl status)
has "Linux 6.16 and later do not wait" "$S" "kvmalloc_state=na"
has "says why" "$S" "kvmalloc_why=builtin"
expect "nothing to switch on there" "$(ctl set kvmalloc 1)" "error=failed"
not_called "nothing is loaded" "insmod"

phone
echo "6.6.30-android15-8-xyz" >"$T/uname"
S=$(ctl status)
has "no build for another kernel series" "$S" "kvmalloc_state=na"
has "says why" "$S" "kvmalloc_why=kernel"
expect "cannot be switched on there" "$(ctl set kvmalloc 1)" "error=failed"

phone
printf '%s\n' "ffffffc000000010 T schedule" "${HOOK}_x" >"$PROC/kallsyms"
S=$(ctl status)
has "a kernel without Android's hook" "$S" "kvmalloc_state=na"
has "says why" "$S" "kvmalloc_why=hook"
expect "cannot be switched on" "$(ctl set kvmalloc 1)" "error=failed"
not_called "nothing is loaded without the hook" "insmod"
expect "the symbol list is read once per boot" "$(cat "$RUN/kvmalloc.hook")" "0"

phone
: >"$T/insmod.fail"
expect "the kernel refuses the module" "$(ctl set kvmalloc 1)" "error=failed"
S=$(ctl status)
has "refusal is an error" "$S" "kvmalloc_state=err"
has "the error is insmod" "$S" "kvmalloc_why=insmod"
[ ! -e "$DATA/kvmalloc.trying" ] && ok || bad "a module that never loaded left a note"
rm -f "$T/insmod.fail"
expect "a later try works" "$(ctl set kvmalloc 1)" "ok=1"
has "and clears the error" "$(ctl status)" "kvmalloc_state=on"

# an update finds the module of the version before it loaded
phone
ctl set kvmalloc 1 >/dev/null
echo 1 >"$SYSMOD/kvmalloc_nowait/version"
: >"$T/calls"
ctl takeover
called "the module of another version is taken out" "rmmod kvmalloc_nowait"
called "and the one of this version goes in" "insmod $KVKO"
expect "which is the one loaded now" "$(cat "$SYSMOD/kvmalloc_nowait/version")" "2"
logged "that is logged" "kvmalloc: the module of another version is out"
: >"$T/calls"
ctl takeover
not_called "a module of this version stays" "rmmod"
ctl set kvmalloc 0 >/dev/null
mkdir -p "$SYSMOD/kvmalloc_nowait/parameters" && echo 1 >"$SYSMOD/kvmalloc_nowait/version"
: >"$T/calls"
ctl takeover
not_called "nothing is loaded for a switch that is off" "insmod"

# the note of a start: it goes when the hook has held, and trips the switch after a reboot
phone
expect "on, with the hook on probation for a second" "$(KV_HOLD=1 ctl set kvmalloc 1)" "ok=1"
[ -f "$DATA/kvmalloc.trying" ] && ok || bad "no note while the hook is on probation"
has "a look in that time leaves the note" "$(KV_HOLD=1 ctl status)" "kvmalloc_state=on"
[ -f "$DATA/kvmalloc.trying" ] && ok || bad "status took the note away early"
sleep 1.3
[ ! -e "$DATA/kvmalloc.trying" ] && ok || bad "the note stays after the hook held"

phone
ctl set kvmalloc 1 >/dev/null
echo "11111111-aaaa 990" >"$DATA/kvmalloc.trying"
S=$(KV_HOLD=3 ctl status)
has "a note nobody took away, same boot" "$S" "kvmalloc_state=on"
[ ! -e "$DATA/kvmalloc.trying" ] && ok || bad "an old note of this boot stays"
has "is no reboot" "$S" "kvmalloc=1"

phone
ctl set kvmalloc 1 >/dev/null
# the phone went down: another boot, nothing loaded, the note still there
echo "11111111-aaaa 1000" >"$DATA/kvmalloc.trying"
echo "22222222-bbbb" >"$PROC/sys/kernel/random/boot_id"
rm -rf "$SYSMOD/kvmalloc_nowait" "$RUN"
: >"$T/calls"
S=$(ctl status)
has "a note from another boot switches the hook off" "$S" "kvmalloc=0"
has "as an error" "$S" "kvmalloc_state=err"
has "that says why" "$S" "kvmalloc_why=reboot"
[ ! -e "$DATA/kvmalloc.trying" ] && ok || bad "the note of the other boot stays"
expect "the switch is saved as off" "$(grep '^KVMALLOC=' "$DATA/conf")" "KVMALLOC=0"
logged "the reboot is logged" "kvmalloc: the phone went down right after the hook was switched on"
ctl apply >/dev/null
not_called "apply leaves it off" "insmod $KVKO"
has "and it stays an error" "$(ctl status)" "kvmalloc_why=reboot"
expect "switching it on by hand tries again" "$(ctl set kvmalloc 1)" "ok=1"
S=$(ctl status)
has "and it is on" "$S" "kvmalloc_state=on"
has "with no reason left" "$S" "kvmalloc_why="

phone
mkdir -p "$DATA" && echo "KVMALLOC=1" >"$DATA/conf"
echo "11111111-aaaa 1000" >"$DATA/kvmalloc.trying"
echo "22222222-bbbb" >"$PROC/sys/kernel/random/boot_id"
ctl apply boot >/dev/null
not_called "a start after such a reboot does not load the hook" "insmod $KVKO"
called "the gpu fix is applied as ever" "insmod $KO addr=0x$ADDR"

phone
mkdir -p "$DATA" && echo "KVMALLOC=1" >"$DATA/conf"
expect "apply at boot" "$(ctl apply boot)" "ok=1"
called "loads the hook when it is wanted" "insmod $KVKO"
has "and it is on" "$(ctl status)" "kvmalloc_state=on"

# ---------------------------------------------------------- what the version before did
# a raised watermark, the program that held the shader compiler, the notes of the floors
phone
mkdir -p "$RUN" "$PROC/4242"
echo 300 >"$VM/watermark_scale_factor" && echo 73 >"$RUN/reserve.stock"
printf '/data/adb/modules/oneui-dejank/bin/hold\0/dev/.oneui-dejank/shaderc.pid\0' >"$PROC/4242/cmdline"
echo 4242 >"$RUN/shaderc.pid" && : >"$RUN/shaderc.on"
echo 1000 >"$RUN/floor.start" && echo 500000 >"$RUN/raw.server"
ctl takeover
expect "the watermark is the phone's own again" "$(cat "$VM/watermark_scale_factor")" "73"
called "the program that held the file is ended" "kill 4242"
for f in reserve.stock shaderc.pid shaderc.on floor.start raw.server; do
    [ ! -e "$RUN/$f" ] && ok || bad "the note $f is left"
done
logged "that is logged" "reserve: retired, back to 73"
logged "and this" "shaderc: retired, the file is let go"
# a process under that number that is something else is left alone
phone
mkdir -p "$RUN" "$PROC/4242"
printf 'sleep\0''20\0' >"$PROC/4242/cmdline" && echo 4242 >"$RUN/shaderc.pid"
expect "apply undoes it as well" "$(ctl apply)" "ok=1"
not_called "but kills nothing that is not the program" "kill 4242"
expect "and leaves a watermark it did not raise" "$(cat "$VM/watermark_scale_factor")" "73"
expect "their switches are gone" "$(ctl set reserve 1)" "error=name"
expect "all of them" "$(ctl set shaderc 1)" "error=name"
expect "Android's own too" "$(ctl set fifo 1)" "error=name"

# ---------------------------------------------------------- real-time threads
# system_server 50 and three of its threads that draw, one that does not;
# System UI and the home app with their render threads
rt_phone() {
    phone
    native system_server 50
    thread 50 51 android.anim
    thread 50 52 android.ui
    thread 50 53 android.display
    thread 50 54 binder:50_1
    app com.android.systemui 100 5000
    thread 100 105 RenderThread
    app com.example.home 200 6000
    thread 200 205 RenderThread
    thread 200 206 hwuiTask1
    mkdir -p "$DATA" && echo "com.example.home" >"$DATA/home"
}
rt_phone
expect "on" "$(ctl set rt 1)" "ok=1"
called "System UI: its main thread and its render thread" "rt on 100 105"
called "the home app: the same" "rt on 200 205"
called "system_server: the three that drive window animations" "rt on 51 52 53"
expect "they are real-time" "$(policy_of 50 53)$(policy_of 100 100)$(policy_of 200 205)" "111"
expect "the others are not" "$(policy_of 50 54)$(policy_of 200 206)" "00"
S=$(ctl status)
has "on" "$S" "rt_state=on"
has "seven found" "$S" "rt_found=7"
has "seven real-time" "$S" "rt_now=7"
has "none set back" "$S" "rt_back=0"
expect "saved" "$(grep '^RT=' "$DATA/conf")" "RT=1"
logged "logged" "rt: on, 7 of 7 threads"
not_called "Android's own switch is left alone when it is off" "setprop"

# something sets one back: the watcher sets it again and counts it
"$T/bin/policy" "$PROC/100/task/105/stat" 0
: >"$T/calls"
ctl watch keep
called "set again" "rt on 105"
has "counted" "$(ctl status)" "rt_back=1"
logged "logged, which thread" "rt ui: RenderThread (105) had been set back to an ordinary thread, set again"
: >"$T/calls"
ctl watch keep
not_called "what is real-time is left alone" "rt"

# a process that starts again: its threads are found anew
app com.android.systemui 110 90000
thread 110 115 RenderThread
ctl watch keep
called "the new System UI" "rt on 110 115"
logged "logged" "rt ui: real-time, threads 110 115 of 110"
has "not counted as set back" "$(ctl status)" "rt_back=1"
# a render thread starts with the first frame
app com.example.home 300 90000
ctl watch keep
called "the new home app: its main thread first" "rt on 300"
thread 300 305 RenderThread
: >"$T/calls"
ctl watch keep
called "then its render thread" "rt on 305"
has "seven again" "$(ctl status)" "rt_now=7"

# off: back to ordinary threads, only in the processes they were found in
: >"$T/calls"
expect "off" "$(ctl set rt 0)" "ok=1"
called "System UI" "rt off 110 115"
called "system_server" "rt off 51 52 53"
expect "ordinary again" "$(policy_of 50 51)$(policy_of 110 115)" "00"
has "off" "$(ctl status)" "rt_state=off"
[ ! -e "$RUN/watch.rt" ] && ok || bad "the watcher still looks after them"
logged "logged" "rt: off"
rt_phone
ctl set rt 1 >/dev/null
app com.example.home 400 99000
: >"$T/calls"
ctl set rt 0 >/dev/null
not_called "a process that has ended takes nothing with it" "rt off 200"

# Android's own switch sets an app back as it leaves the front: it goes off,
# and is still at work until Android has started again
rt_phone
mkdir -p "$T/props" && echo 1 >"$T/props/sys.use_fifo_ui"
expect "on with Android's switch on" "$(ctl set rt 1)" "ok=1"
called "Android's switch is turned off" "setprop sys.use_fifo_ui 0"
has "Android has to start again" "$(ctl status)" "rt_state=restart"
logged "logged" "fifo: Android's own switch 0, in effect once Android starts again"
native system_server 60
thread 60 61 android.anim
has "after that it is on" "$(ctl status)" "rt_state=on"
expect "soft" "$(ctl soft)" "ok=1"
sleep 0.5
called "Android is asked to start again" "am restart"
logged "soft is logged" "Android is started again"

# the program could not set them
rt_phone
: >"$T/rt.fail"
expect "refused" "$(ctl set rt 1)" "error=failed"
S=$(ctl status)
has "an error" "$S" "rt_state=err"
logged "with what the program said" "rt ui: not set: rt: 100: Operation not permitted"
[ ! -e "$RUN/watch.rt" ] && ok || bad "a watcher tries again and again"
rm -f "$T/rt.fail"
expect "a new try works" "$(ctl set rt 1)" "ok=1"
has "and the error is gone" "$(ctl status)" "rt_state=on"

# a build without the program
rt_phone
rm -f "$T/mod/bin/rt"
S=$(ctl status)
has "not available" "$S" "rt_state=na"
has "says why" "$S" "rt_why=build"
expect "cannot be switched on" "$(ctl set rt 1)" "error=failed"

# apply, at boot and later; with nothing kept the watcher still looks after them
rt_phone
printf 'KEEP_UI=0\nKEEP_HOME=0\n' >"$DATA/conf"
expect "apply at boot" "$(ctl apply boot)" "ok=1"
called "sets them" "rt on 100 105"
rm -f "$RUN/watch.rt"
ctl watch
[ -e "$RUN/watch.rt" ] && ok || bad "the watcher at boot does not look after them"
printf 'RT=0\nKEEP_UI=0\nKEEP_HOME=0\n' >"$DATA/conf"
rt_phone
printf 'RT=0\nKEEP_UI=0\nKEEP_HOME=0\n' >"$DATA/conf"
ctl apply >/dev/null
ctl watch
not_called "switched off, nothing is set" "rt"

# ---------------------------------------------------------- the display service's request
# early in boot: once Qualcomm's script has set the request on, before the
# display service starts and reads it
phone
rm -f "$T/pids/$COMPOSER"
: >"$T/props/$HINT_PROP"
echo running >"$T/props/init.svc.qti_display_boot"
ctl early
sleep 0.3
not_called "not before the vendor has set it" "setprop $HINT_PROP"
echo 1 >"$T/props/$HINT_PROP"
sleep 0.3
not_called "nor while its script still runs" "setprop $HINT_PROP"
echo stopped >"$T/props/init.svc.qti_display_boot"
sleep 0.5
called "early: off in the display service" "setprop $HINT_PROP 0"
native "$COMPOSER" 40
S=$(ctl status)
has "on" "$S" "hint_state=on"
has "nothing to say" "$S" "hint_why="
logged "logged" "hint: 0"
expect "the phone's own value is noted" "$(cat "$RUN/hint.stock")" "1"

# switched off while the display service runs: in effect once it starts again
: >"$T/calls"
expect "off" "$(ctl set hint 0)" "ok=1"
called "back to the phone's own value" "setprop $HINT_PROP 1"
has "the display service has to start again" "$(ctl status)" "hint_state=restart"
logged "logged" "hint: 1, in effect once the display service starts again"
expect "saved" "$(grep '^HINT=' "$DATA/conf")" "HINT=0"
expect "soft" "$(ctl soft)" "ok=1"
sleep 0.5
called "the display service is stopped; Android's services start again after it" "kill 40"
not_called "not Android alone" "am restart"
logged "logged" "the display service is started again, and Android with it"
has "then it is off" "$(ctl status)" "hint_state=off"

# on, later in boot: the same
expect "on" "$(ctl set hint 1)" "ok=1"
has "restart" "$(ctl status)" "hint_state=restart"
native "$COMPOSER" 50
has "on once it has started again" "$(ctl status)" "hint_state=on"
: >"$T/calls"
expect "on again" "$(ctl set hint 1)" "ok=1"
not_called "nothing to change" "setprop"

# at boot and by apply, with the rest
phone
expect "apply at boot" "$(ctl apply boot)" "ok=1"
called "apply sets it" "setprop $HINT_PROP 0"
phone
mkdir -p "$DATA" && printf 'HINT=0\n' >"$DATA/conf"
ctl apply >/dev/null
ctl early
not_called "switched off, nothing is set" "setprop $HINT_PROP"

# paused after a start that did not finish: nothing early either
phone
mkdir -p "$DATA" && : >"$DATA/paused"
ctl early
not_called "paused" "setprop"

# set by hand before: the value the vendor's boot script sets is the phone's own
phone
echo 0 >"$T/props/$HINT_PROP"
has "on, by hand" "$(ctl status)" "hint_state=on"
ctl set hint 0 >/dev/null
called "back to the vendor's value" "setprop $HINT_PROP 1"
# a script that sets different values on different chips says nothing
phone
echo 0 >"$T/props/$HINT_PROP"
sed -i "0,/ 1\$/s// 0/" "$HINT_SCRIPT"
has "not known: what there is now" "$(ctl status)" "hint_why=unused"
# the vendor never set it on this chip: nothing to do, and nothing to wait for for ever
phone
rm -f "$T/pids/$COMPOSER"
: >"$T/props/$HINT_PROP"
echo running >"$T/props/init.svc.qti_display_boot"
export HINT_WAIT=4
ctl early
echo stopped >"$T/props/init.svc.qti_display_boot"
sleep 0.6
export HINT_WAIT=40
not_called "nothing set" "setprop"
has "not needed" "$(ctl status)" "hint_why=unused"

# the perf service acts on the request on this chip: left alone
phone
perf_cfg true "canoe,alor"
S=$(ctl status)
has "not available" "$S" "hint_state=na"
has "says why" "$S" "hint_why=used"
expect "cannot be switched on" "$(ctl set hint 1)" "error=failed"
ctl early
not_called "not early either" "setprop"
phone
perf_cfg true
has "a configuration for every chip counts" "$(ctl status)" "hint_why=used"
phone
perf_cfg true "pineapple,sun"
has "one for other chips does not" "$(ctl status)" "hint_state=off"
phone
perf_cfg false
has "nor one switched off" "$(ctl status)" "hint_state=off"
phone
rm -f "$PERF_DIRS/perfboostsconfig.xml"
has "nor none at all" "$(ctl status)" "hint_state=off"

# the display service does not send it: nothing to do
phone
echo 0 >"$T/props/$HINT_PROP"
echo "$HINT_PROP=0" >"$BUILDPROP"
: >"$HINT_SCRIPT"
S=$(ctl status)
has "not needed" "$S" "hint_state=na"
has "says why" "$S" "hint_why=unused"
phone
: >"$T/props/$HINT_PROP"
: >"$HINT_SCRIPT"
has "a display service without the setting" "$(ctl status)" "hint_why=unused"

# ---------------------------------------------------------- kept in RAM
phone
echo "cpu io" >"$CG/cgroup.controllers"
S=$(ctl status)
has "no memory controller" "$S" "ui_state=na"
has "says why" "$S" "keep_why=controller"
expect "cannot be switched on" "$(ctl set ui 1)" "error=failed"

phone
S=$(ctl status)
has "System UI is wanted by default" "$S" "ui=1"
has "the home app too" "$S" "home=1"
has "system_server is not" "$S" "server=0"
has "nothing applied yet" "$S" "ui_state=off"
has "the home app is named" "$S" "home_app=com.sec.android.app.launcher"
has "a system process that is not there cannot be kept" "$S" "server_state=none"
if printf '%s\n' "$S" | grep -q '^sf\|^composer\|^alloc'; then bad "a switch that is gone is still reported"; else ok; fi

phone
app com.android.systemui 100 5000
app com.example.home 200 6000
expect "System UI on" "$(ctl set ui 1)" "ok=1"
expect "the controller is switched on at the root" "$(cat "$CG/cgroup.subtree_control")" "+memory"
expect "no floor" "$(cat "$CG/dejank-ui/memory.min")" "0"
expect "none of its heap is swapped" "$(cat "$CG/dejank-ui/memory.swap.max")" "0"
called "System UI is restarted into its group" "kill 100"
not_called "the home app is left alone" "kill 200"
expect "the new process is in the group" "$(cat "$CG/dejank-ui/cgroup.procs")" "101"
[ ! -d "$CG/dejank-home" ] && ok || bad "one switch made another group"
expect "the switch is saved" "$(grep '^KEEP_UI=' "$DATA/conf")" "KEEP_UI=1"
logged "it is logged" "keep ui: on"
S=$(ctl status)
has "System UI is on" "$S" "ui_state=on"
has "what its group holds" "$S" "ui_kb=641291"
has "its heap, which is what is kept" "$S" "ui_heap_kb=292968"
has "the home app is not applied" "$S" "home_state=off"
printf '%s\n' "anon 400000000" "file 390000000" "shmem 8000000" "file_mapped 282000000" >"$CG/dejank-ui/memory.stat"
has "the heap as it is now" "$(ctl status)" "ui_heap_kb=390625"

expect "the home app on" "$(ctl set home 1)" "ok=1"
called "the default home app is restarted into its own group" "kill 200"
expect "it is in its group" "$(cat "$CG/dejank-home/cgroup.procs")" "201"
expect "the home app is remembered" "$(cat "$DATA/home")" "com.example.home"
has "it is named" "$(ctl status)" "home_app=com.example.home"
expect "it has no floor" "$(cat "$CG/dejank-home/memory.min")" "0"
expect "and none of its heap is swapped" "$(cat "$CG/dejank-home/memory.swap.max")" "0"

# a restarted app shows up outside its group; the watcher brings it in
app com.example.home 300 99000
has "the new one is outside" "$(ctl status)" "home_state=wait"
ctl watch keep
has "the watcher moved it" "$(ctl status)" "home_state=on"
not_called "without restarting it again" "kill 300"
"$T/bin/gone" 300
rm -f "$T/pids/com.example.home"
app com.example.home 310 290400
ctl watch keep
has "the home app is back in its group" "$(ctl status)" "home_state=on"
expect "the home app off" "$(ctl set home 0)" "ok=1"
expect "the home app on again" "$(ctl set home 1)" "ok=1"

expect "System UI off" "$(ctl set ui 0)" "ok=1"
[ ! -d "$CG/dejank-ui" ] && ok || bad "the group is removed"
has "the home app stays on" "$(ctl status)" "home_state=on"
expect "the controller stays while a group is left" "$(cat "$CG/cgroup.subtree_control")" "+memory"
[ -f "$RUN/watch.token" ] && ok || bad "the watcher is stopped although a switch is on"
expect "the home app off" "$(ctl set home 0)" "ok=1"
# (the files here are plain ones: a process that moved twice is listed twice)
expect "back where it came from, or to the root when that is gone" "$(sort -u "$CG/cgroup.procs" | tr '\n' ' ')" "101 310 "
expect "the controller is switched off again" "$(cat "$CG/cgroup.subtree_control")" "-memory"
[ ! -e "$RUN/watch.token" ] && ok || bad "the watcher is left running"
logged "off is logged" "keep home: off"

# a process that has only just started is moved, not restarted
phone
app com.android.systemui 100 99500
expect "on, young process" "$(ctl set ui 1)" "ok=1"
not_called "no restart" "kill"
expect "moved" "$(cat "$CG/dejank-ui/cgroup.procs")" "100"
expect "where it came from is noted" "$(cat "$RUN/origin.100")" "/apps/uid_10056/pid_100"
ctl set ui 0 >/dev/null
expect "and it goes back there" "$(cat "$CG/apps/uid_10056/pid_100/cgroup.procs")" "100"

# a controller that someone else switched on is not switched off
phone
echo "memory" >"$CG/cgroup.subtree_control"
ctl set ui 1 >/dev/null
ctl set ui 0 >/dev/null
expect "left as found" "$(cat "$CG/cgroup.subtree_control")" "memory"

# no default home app: Samsung's launcher
phone
printf '%s\n' "android/com.android.internal.app.ResolverActivity" >"$T/home.out"
app com.sec.android.app.launcher 400 5000
ctl set home 1 >/dev/null
called "falls back to One UI Home" "kill 400"

# the system processes: moved as they are, never restarted

phone
native system_server 50
native surfaceflinger 60
native android.hardware.audio.service 90
app com.android.systemui 100 5000
S=$(ctl status)
has "found: system_server" "$S" "server_state=off"
expect "system_server on" "$(ctl set server 1)" "ok=1"
expect "system_server is in its group" "$(cat "$CG/dejank-server/cgroup.procs")" "50"
expect "where it came from is noted" "$(cat "$RUN/origin.50")" "/system/uid_1000/pid_50"
not_called "nothing is ever restarted for it" "kill"
[ ! -d "$CG/dejank-ui" ] && ok || bad "a system switch applied System UI as well"
S=$(ctl status)
has "system_server is on" "$S" "server_state=on"
has "System UI is still not applied" "$S" "ui_state=off"
expect "saved" "$(grep '^KEEP_SERVER=' "$DATA/conf")" "KEEP_SERVER=1"

# a system_server that came back is brought in by the watcher
native system_server 55
has "the new one is outside" "$(ctl status)" "server_state=wait"
ctl watch keep
has "the watcher moved it" "$(ctl status)" "server_state=on"
not_called "without restarting anything" "kill"
expect "system_server keeps its heap as the apps do" "$(cat "$CG/dejank-server/memory.swap.max")" "0"
expect "with no floor" "$(cat "$CG/dejank-server/memory.min")" "0"

expect "system_server off" "$(ctl set server 0)" "ok=1"
expect "back where it came from" "$(cat "$CG/system/uid_1000/pid_55/cgroup.procs")" "55"

# no such process
phone
expect "nothing to keep" "$(ctl set server 1)" "error=failed"
[ ! -d "$CG/dejank-server" ] && ok || bad "a group was left behind for a process that is not there"
expect "the controller is not left on" "$(cat "$CG/cgroup.subtree_control")" "-memory"

# an update from a version with floors, or with all of a group kept
phone
native system_server 50
app com.android.systemui 100 5000
app com.example.home 200 6000
mkdir -p "$DATA" && echo "com.example.home" >"$DATA/home"
ctl set ui 1 >/dev/null
ctl set home 1 >/dev/null
ctl set server 1 >/dev/null
echo max >"$CG/dejank-ui/memory.min"
echo 500000K >"$CG/dejank-home/memory.min" && echo max >"$CG/dejank-home/memory.swap.max"
echo 615150K >"$CG/dejank-server/memory.min" && echo max >"$CG/dejank-server/memory.swap.max"
ctl watch keep
expect "update: what was kept entire has no floor now" "$(cat "$CG/dejank-ui/memory.min")" "0"
expect "update: the floor of the home app is gone" "$(cat "$CG/dejank-home/memory.min")" "0"
expect "update: and its heap is no longer swapped" "$(cat "$CG/dejank-home/memory.swap.max")" "0"
expect "update: system_server has no floor either" "$(cat "$CG/dejank-server/memory.min")" "0"
expect "update: and keeps its heap" "$(cat "$CG/dejank-server/memory.swap.max")" "0"

# switches of versions before this one: SurfaceFlinger and the two display
# services were moved as they were and brought next to nothing with them
phone
native surfaceflinger 60
native vendor.qti.hardware.display.composer-service 70
app com.android.systemui 100 5000
ctl set ui 1 >/dev/null
sleep 0.3
for old in sf composer; do
    mkdir -p "$CG/dejank-$old" && echo 1024K >"$CG/dejank-$old/memory.min"
    : >"$RUN/watch.$old" && echo 900 >"$RUN/raw.$old"
done
echo 60 >"$CG/dejank-sf/cgroup.procs" && echo "/system/uid_1000/pid_60" >"$RUN/origin.60"
echo 70 >"$CG/dejank-composer/cgroup.procs" && echo "/system/uid_1000/pid_70" >"$RUN/origin.70"
: >"$CG/system/uid_1000/pid_60/cgroup.procs"
: >"$CG/system/uid_1000/pid_70/cgroup.procs"
echo "KEEP_SF=1" >>"$DATA/conf"
# one build noted the process each floor was worked out for
echo 101 >"$RUN/of.ui"
ctl takeover
sleep 0.3
[ ! -e "$RUN/of.ui" ] && ok || bad "an update left the note of a build that let floors only go up"
[ ! -d "$CG/dejank-sf" ] && [ ! -d "$CG/dejank-composer" ] && ok || bad "an update left the groups of switches that are gone"
expect "SurfaceFlinger is back where it came from" "$(cat "$CG/system/uid_1000/pid_60/cgroup.procs")" "60"
expect "the composer service too" "$(cat "$CG/system/uid_1000/pid_70/cgroup.procs")" "70"
[ ! -e "$RUN/watch.sf" ] && [ ! -e "$RUN/raw.composer" ] && ok || bad "their marks stay"
[ -d "$CG/dejank-ui" ] && ok || bad "taking them down took System UI's group as well"
expect "the controller stays on for what is still kept" "$(cat "$CG/cgroup.subtree_control")" "+memory"
expect "their names are no switches any more" "$(ctl set sf 1)" "error=name"
ctl set ui 1 >/dev/null
if grep -q 'KEEP_SF\|KEEP_COMPOSER\|KEEP_ALLOC' "$DATA/conf"; then bad "a switch that is gone is saved again"; else ok; fi

# Android 17 does this itself where SystemMemoryBudgetManager is at work
phone
app com.android.systemui 100 5000
echo "SystemMemoryBudgetManager:" >"$T/dumpsys.out"
mkdir -p "$CG/system" && echo 1073741824 >"$CG/system/memory.min"
S=$(ctl status)
has "Android keeps them itself" "$S" "keep_why=official"
has "so the switches are not available" "$S" "ui_state=na"
expect "and cannot be turned on" "$(ctl set ui 1)" "error=failed"
[ ! -d "$CG/dejank-ui" ] && ok || bad "a group was made although Android does it itself"
expect "apply leaves it alone as well" "$(ctl apply)" "ok=1"
not_called "nothing is restarted" "kill"
has "the other fixes still apply" "$(ctl status)" "gpu_state=on"
expect "the answer is kept for this build" "$(cat "$DATA/official")" "1 1"
ctl watch
[ ! -d "$CG/dejank-ui" ] && ok || bad "the watcher made a group although Android does it itself"

# the service is there but has set no floors: not at work
phone
app com.android.systemui 100 5000
echo "SystemMemoryBudgetManager:" >"$T/dumpsys.out"
has "a service that does nothing does not count" "$(ctl status)" "keep_why="
expect "so it can be turned on" "$(ctl set ui 1)" "ok=1"

# floors someone set by hand do not count without the service
phone
mkdir -p "$CG/apps" && echo 734003200 >"$CG/apps/memory.min"
echo "No dumpable named SystemMemoryBudgetManager" >"$T/dumpsys.out"
has "no service, no official mechanism" "$(ctl status)" "keep_why="

# at boot the watcher sets up what is switched on
phone
native system_server 50
app com.android.systemui 100 99500
app com.example.home 200 5000
mkdir -p "$DATA" && printf 'KEEP_UI=1\nKEEP_HOME=0\nKEEP_SERVER=1\n' >"$DATA/conf" && echo "com.example.home" >"$DATA/home"
ctl watch
S=$(ctl status)
has "boot: System UI" "$S" "ui_state=on"
has "boot: system_server" "$S" "server_state=on"
has "boot: what is off stays off" "$S" "home_state=off"
not_called "boot: system_server is not restarted" "kill 50"
not_called "boot: nor an app that is switched off" "kill 200"

# the watcher applies nothing when everything is off
phone
mkdir -p "$DATA" && printf 'KEEP_UI=0\nKEEP_HOME=0\n' >"$DATA/conf"
app com.android.systemui 100 5000
ctl watch
[ ! -d "$CG/dejank-ui" ] && ok || bad "watcher made a group with everything off"

# settings and groups of the versions before
phone
app com.android.systemui 100 5000
app com.example.home 200 6000
native system_server 50
mkdir -p "$DATA" && printf 'GPU=0\nRESERVE=0\nPIN=1\nSYS=1\n' >"$DATA/conf"
S=$(ctl status)
has "the old switch for both apps: System UI" "$S" "ui=1"
has "and the home app" "$S" "home=1"
has "the test build's switch" "$S" "server=1"
mkdir "$CG/dejank" "$CG/dejank-sys"
echo 100 >"$CG/dejank/cgroup.procs" && echo 200 >>"$CG/dejank/cgroup.procs" && echo 50 >"$CG/dejank-sys/cgroup.procs"
echo "+memory" >"$CG/cgroup.subtree_control" && mkdir -p "$RUN" && : >"$RUN/pin.root"
expect "apply" "$(ctl apply)" "ok=1"
expect "System UI is restarted into its own group" "$(cat "$CG/dejank-ui/cgroup.procs")" "101"
expect "the home app too" "$(cat "$CG/dejank-home/cgroup.procs")" "201"
expect "system_server is moved" "$(cat "$CG/dejank-server/cgroup.procs")" "50"
[ ! -d "$CG/dejank" ] && [ ! -d "$CG/dejank-sys" ] && ok || bad "an old group is left"
expect "the controller stays on" "$(cat "$CG/cgroup.subtree_control")" "+memory"
printf 'PIN=0\n' >"$DATA/conf"
S=$(ctl status)
has "the old switch, off" "$S" "ui=0"
has "for both" "$S" "home=0"

# ---------------------------------------------------------- start-up guard
phone
ctl guard
expect "first start goes ahead" "$?" "0"
expect "and is marked" "$(cat "$DATA/starting")" "11111111-aaaa"
ctl guard
expect "a second run in the same boot goes ahead" "$?" "0"
ctl settled
[ ! -e "$DATA/starting" ] && ok || bad "settled clears the mark"

ctl guard
echo "22222222-bbbb" >"$PROC/sys/kernel/random/boot_id"
ctl guard
expect "a start that never settled pauses the next boot" "$?" "1"
has "paused" "$(ctl status)" "paused=1"
logged "pause is logged" "paused: the last start did not finish"
app com.android.systemui 100 5000
ctl watch
[ ! -d "$CG/dejank-ui" ] && ok || bad "paused watcher made a group"
expect "resume" "$(ctl resume)" "ok=1"
S=$(ctl status)
has "no longer paused" "$S" "paused=0"
has "resume applies gpu" "$S" "gpu_state=on"
has "resume applies the threads" "$S" "rt_state=on"
has "resume applies what is kept in RAM" "$S" "ui_state=on"

# ---------------------------------------------------------- apply
phone
app com.android.systemui 100 5000
ctl set gpu 0 >/dev/null
expect "apply at boot" "$(ctl apply boot)" "ok=1"
S=$(ctl status)
has "a fix that is off stays off" "$S" "gpu_state=off"
has "the threads are applied" "$S" "rt_state=on"
has "what is kept in RAM is left to the watcher" "$S" "ui_state=off"
expect "apply now" "$(ctl apply)" "ok=1"
S=$(ctl status)
has "System UI is applied" "$S" "ui_state=on"
has "what is off stays off" "$S" "server_state=none"

# ---------------------------------------------------------- settings file
phone
mkdir -p "$DATA"
printf '%s\n' 'GPU=0' 'RT=2' 'KEEP_UI=$(touch "$T/executed")' 'junk' 'EVIL=1; touch "$T/executed"' 'KEEP_SERVER=1' 'KEEP_SF=1' 'RESERVE=1' 'FIFO=1' >"$DATA/conf"
S=$(ctl status)
has "a saved 0 is read" "$S" "gpu=0"
has "anything but 0 or 1 is ignored" "$S" "rt=1"
has "a value that is a command is ignored" "$S" "ui=1"
has "a saved 1 is read" "$S" "server=1"
has "a missing key keeps its default" "$S" "home=1"
has "a key that is not there is off where off is the default" "$S" "kvmalloc=0"
ctl set gpu 1 >/dev/null
if grep -q 'RESERVE\|FIFO\|SHADERC' "$DATA/conf"; then bad "a switch that is gone is saved again"; else ok; fi
[ ! -e "$T/executed" ] && ok || bad "something in the settings file was executed"
expect "unknown switch" "$(ctl set blur 1)" "error=name"
expect "unknown value" "$(ctl set gpu 2)" "error=value"

# ---------------------------------------------------------- the whole start
phone
app com.android.systemui 100 5000
app com.example.home 200 6000
mkdir -p "$DATA" && echo "com.example.home" >"$DATA/home"
# service.sh calls "sh dejank.sh ..."; that sh gets the stand-ins as well
export SHELL_CMD
echo 'sh() { $SHELL_CMD -c '"'"'. "$T/prelude.sh"; . "$0"'"'"' "$@"; }' >"$T/prelude-sh.sh"
rm -f "$T/pids/$COMPOSER"
PATH="$T/bin:$PATH" $SHELL_CMD -c '. "$T/prelude.sh"; . "$T/prelude-sh.sh"; . "$0"' "$T/mod/post-fs-data.sh"
native "$COMPOSER" 40
PATH="$T/bin:$PATH" BOOT_SETTLE=0 SETTLED_AFTER=0 $SHELL_CMD -c '. "$T/prelude.sh"; . "$T/prelude-sh.sh"; . "$0"' "$T/mod/service.sh"
sleep 1
S=$(ctl status)
has "service: gpu" "$S" "gpu_state=on"
has "service: the threads" "$S" "rt_state=on"
has "post-fs-data: the display service's request, before it started" "$S" "hint_state=on"
has "service: System UI" "$S" "ui_state=on"
has "service: the home app" "$S" "home_state=on"
expect "service: System UI has no floor" "$(cat "$CG/dejank-ui/memory.min")" "0"
expect "service: the home app is not swapped" "$(cat "$CG/dejank-home/memory.swap.max")" "0"
[ ! -e "$DATA/starting" ] && ok || bad "service: the start settled"

echo "$SHELL_CMD: $pass passed, $fail failed"
[ "$fail" = 0 ]
