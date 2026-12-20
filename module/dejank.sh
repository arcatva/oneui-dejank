#!/system/bin/sh
# One UI Dejank: fixes for animation stutter, each with its own switch.
#
#   sh dejank.sh status
#   sh dejank.sh set <name> <0|1>
#   sh dejank.sh apply        everything that is switched on, now
#   sh dejank.sh resume       after a start that did not finish
#   sh dejank.sh soft         starts Android again, on the running kernel
#   sh dejank.sh log [lines]
#
# rt       the threads that draw the system's animations run as real-time
#          threads, so a frame does not wait for a CPU behind other apps
# hint     Qualcomm's display service stops asking the perf service for
#          clocks on each frame and waiting for the answer, where the perf
#          service is set up to ignore that request anyway
# gpu      loads kgsl_nowait.ko: the Adreno driver takes a smaller block of
#          memory at once instead of waiting for a large one
# kvmalloc loads kvmalloc_nowait.ko: a kernel request that can do without
#          contiguous memory no longer frees memory on the spot to get it,
#          as from Linux 6.16; off unless switched on
#
# Kept in RAM, one switch and one memory group per process:
#   ui home   System UI and the home app; on by default, restarted once into
#             their groups
#   server    system_server; moved as it is, so what it holds by then stays
#             with the group it came from
# A group keeps its heap: none of its anonymous memory is swapped out. It has
# no floor, and its file pages are the system's to reclaim as anywhere. Two
# other rules were on the phone before this:
#   - a floor of nine tenths of what the process held, after Android's
#     SystemMemoryBudgetManager, followed the home app down while it was in
#     the background, to 28 MB for a home app holding 228 MB
#   - keeping a group entire held on to its file cache as well: 388 MB of it
#     in 19 hours and growing, and what could no longer be taken from it was
#     taken from the rest, SurfaceFlinger's code included
# Where Android keeps these processes in RAM itself, these switches cannot be
# turned on.
#
# Versions before this one also raised vm.watermark_scale_factor and held the
# GPU driver's shader compiler in RAM. No trace showed either to help; an
# update undoes both.
#
# Nothing is written to /system or /vendor; a reboot undoes all of it.

MODDIR=${0%/*}
DATA=${DATA:-/data/adb/oneui-dejank} # settings and log
RUN=${RUN:-/dev/.oneui-dejank}       # this boot only
PROC=${PROC:-/proc}
VM=${VM:-/proc/sys/vm}
SYSMOD=${SYSMOD:-/sys/module}
CG=${CG:-/sys/fs/cgroup}
RMDIR=${RMDIR:-rmdir}
KILL=${KILL:-kill}
# where the watcher goes to be nobody's child: the top of each hierarchy
FREE=${FREE-"$CG /acct /dev/cg2_bpf /dev/freezer"}
# and where it takes its share of the CPUs from
BACK=${BACK-"/dev/cpuset /dev/cpuctl /dev/blkio"}
REVIVE=${REVIVE:-1}
NAP=${NAP:-0.1}
KEEP="ui home server"
RETIRED="sf composer alloc" # switches of versions before this one
CONF=$DATA/conf
LOG=$DATA/log
GUARD=$DATA/starting
PAUSE=$DATA/paused
WSF=$VM/watermark_scale_factor
KPARAM=$SYSMOD/kgsl_nowait/parameters
KVPARAM=$SYSMOD/kvmalloc_nowait/parameters
KV_HOOK=__traceiter_android_vh_adjust_kvmalloc_flags
KV_VERSION=2 # of kvmalloc_nowait.ko as this script expects it
KV_TRY=$DATA/kvmalloc.trying   # the boot and second the hook was switched on in, until it has held
KV_TRIP=$DATA/kvmalloc.tripped # the phone went down before that
KV_HOLD=${KV_HOLD:-3}
RT_BIN=$MODDIR/bin/rt
RT_KEYS="ui home server"
FIFO_PROP=sys.use_fifo_ui
FIFO_MARK=$RUN/fifo.live # system_server's pid and what it started with, while the property says otherwise
HINT_PROP=vendor.display.enable_perf_hint_large_comp_cycle
HINT_ID=1097 # the request's number in the perf service's configuration
HINT_STOCK=$RUN/hint.stock # the phone's own value, once this script has changed it
HINT_MARK=$RUN/hint.live   # the display service's pid and what it started with, while the property says otherwise
HW=${HW:-/vendor/bin/hw}
PERF_DIRS=${PERF_DIRS-"/vendor/etc/perf /odm/etc/perf"}
HINT_SCRIPT=${HINT_SCRIPT:-/vendor/bin/init.qti.display_boot.sh} # where Qualcomm sets it during boot
HINT_SVC=qti_display_boot                                         # and the service that runs that
HINT_WAIT=${HINT_WAIT:-1200}                                       # rounds to wait for it at boot
HINT_POLL=${HINT_POLL:-0.05}                                       # s a round
STOCK_FILES=${STOCK_FILES-"/vendor/build.prop /vendor/default.prop /odm/etc/build.prop /vendor/odm/etc/build.prop $HINT_SCRIPT"}
SOFT_AFTER=${SOFT_AFTER:-1}
SYSTEMUI=com.android.systemui
HOME_FALLBACK=com.sec.android.app.launcher

is_num() {
    case $1 in '' | *[!0-9]*) return 1 ;; esac
    return 0
}

log() {
    echo "$(date '+%m-%d %H:%M:%S') $*" >>"$LOG" 2>/dev/null
    lines=$(wc -l <"$LOG" 2>/dev/null)
    if is_num "$lines" && [ "$lines" -gt 400 ]; then
        tail -n 200 "$LOG" >"$LOG.tmp" 2>/dev/null && mv "$LOG.tmp" "$LOG"
    fi
}

# Only these keys with 0 or 1 are read; nothing in the file is executed.
load_conf() {
    RT=1
    HINT=1
    GPU=1
    KV=0
    K_ui=1
    K_home=1
    K_server=0
    c_pin=
    c_sys=
    c_new=0
    [ -f "$CONF" ] || return 0
    while IFS='=' read -r k v || [ -n "$k" ]; do
        case $v in 0 | 1) ;; *) continue ;; esac
        case $k in
        RT) RT=$v ;;
        HINT) HINT=$v ;;
        GPU) GPU=$v ;;
        KVMALLOC) KV=$v ;;
        KEEP_UI) K_ui=$v && c_new=1 ;;
        KEEP_HOME) K_home=$v && c_new=1 ;;
        KEEP_SERVER) K_server=$v && c_new=1 ;;
        PIN) c_pin=$v ;;
        SYS) c_sys=$v ;;
        esac
    done <"$CONF"
    # settings from before 0.2: one switch for System UI and Home together
    if [ "$c_new" = 0 ]; then
        if [ -n "$c_pin" ]; then K_ui=$c_pin && K_home=$c_pin; fi
        if [ -n "$c_sys" ]; then K_server=$c_sys; fi
    fi
    return 0
}

save_conf() {
    printf 'RT=%s\nHINT=%s\nGPU=%s\nKVMALLOC=%s\nKEEP_UI=%s\nKEEP_HOME=%s\nKEEP_SERVER=%s\n' \
        "$RT" "$HINT" "$GPU" "$KV" "$K_ui" "$K_home" "$K_server" >"$CONF.tmp" && mv "$CONF.tmp" "$CONF"
}

# wanted <key>: is this switch on in the settings?
wanted() {
    eval "w=\$K_$1"
    [ "$w" = 1 ]
}

boot_id() {
    BOOT=$(cat "$PROC/sys/kernel/random/boot_id" 2>/dev/null)
    [ -n "$BOOT" ] || BOOT=unknown
}

nap() {
    sleep "$NAP" 2>/dev/null || sleep 1
}

# detach <command>: this script once more, on its own and outliving the caller
detach() {
    if command -v setsid >/dev/null 2>&1; then
        setsid sh "$0" "$@" </dev/null >/dev/null 2>&1 &
    else
        nohup sh "$0" "$@" </dev/null >/dev/null 2>&1 &
    fi
}

# ----------------------------------------------------------------- gpu

# KMI: the kernel series, e.g. android16-6.12 for release 6.12.58-android16-6-...
# KMAJ, KMIN: the kernel version, 6 and 12 there; empty when it cannot be read
series() {
    KMI=
    KMAJ=
    KMIN=
    rel=$(uname -r 2>/dev/null)
    kv=${rel%%-*}
    case $kv in
    [0-9]*.[0-9]*)
        KMAJ=${kv%%.*}
        KMIN=${kv#*.}
        KMIN=${KMIN%%.*}
        case $KMAJ$KMIN in *[!0-9]*) KMAJ= && KMIN= ;; esac
        ;;
    esac
    case $rel in
    [0-9]*.[0-9]*.*-android[0-9]*-*)
        kv=${kv%.*}
        gen=${rel#*-}
        gen=${gen%%-*}
        case $kv$gen in *[!a-z0-9.]*) ;; *) KMI=$gen-$kv ;; esac
        ;;
    esac
    return 0
}

# KO: the build of the kernel module for this kernel series, or empty
gpu_ko() {
    KO=
    series
    [ -n "$KMI" ] && [ -f "$MODDIR/kmod/kgsl_nowait-$KMI.ko" ] && KO=$MODDIR/kmod/kgsl_nowait-$KMI.ko
    return 0
}

# ADDR: where the driver keeps the number, or empty when this driver has none.
# The driver keeps it in a variable of its own, so the address has to come
# from the kernel's symbol list; that is read once per boot.
gpu_addr() {
    ADDR=$(cat "$RUN/gpu.addr" 2>/dev/null)
    if [ -n "$ADDR" ]; then
        [ "$ADDR" = none ] && ADDR=
        return 0
    fi
    kptr=$PROC/sys/kernel/kptr_restrict
    old=$(cat "$kptr" 2>/dev/null)
    echo 1 >"$kptr" 2>/dev/null
    grep ' kgsl_pool_retry_min_order' "$PROC/kallsyms" >"$RUN/gpu.sym" 2>/dev/null
    is_num "$old" && echo "$old" >"$kptr" 2>/dev/null
    found=0
    while read -r a t sym mod; do
        [ "$sym" = kgsl_pool_retry_min_order ] && [ "$mod" = "[msm_kgsl]" ] && ADDR=$a && found=1
    done <"$RUN/gpu.sym"
    rm -f "$RUN/gpu.sym"
    case $ADDR in
    '' | *[!0-9a-f]*) ADDR= ;;
    *[!0]*) ;;
    *)
        # all zeros: the kernel would not show the address; ask again next time
        ADDR=
        return 0
        ;;
    esac
    [ "$found" = 1 ] && [ -n "$ADDR" ] && echo "$ADDR" >"$RUN/gpu.addr" && return 0
    echo none >"$RUN/gpu.addr"
}

# GPU_STATE: on, off, err (insmod failed) or na. GPU_WHY for na:
#   driver   no Adreno driver loaded as a module
#   setting  this driver has no such number: it never waits, nothing to fix
#   kernel   the number is there, but there is no build for this kernel series
gpu_state() {
    GPU_WHY=
    GPU_WAS=
    gpu_ko
    if [ -d "$KPARAM" ]; then
        GPU_WAS=$(cat "$KPARAM/saved" 2>/dev/null)
        if [ "$(cat "$KPARAM/enabled" 2>/dev/null)" = 1 ]; then GPU_STATE=on; else GPU_STATE=off; fi
        return 0
    fi
    GPU_STATE=na
    if [ ! -d "$SYSMOD/msm_kgsl" ]; then
        GPU_WHY=driver
        return 0
    fi
    gpu_addr
    if [ -z "$ADDR" ]; then
        GPU_WHY=setting
    elif [ -z "$KO" ]; then
        GPU_WHY=kernel
    elif [ -f "$RUN/gpu.err" ]; then
        GPU_STATE=err
        GPU_WHY=insmod
    else
        GPU_STATE=off
    fi
}

gpu_on() {
    if [ -d "$KPARAM" ]; then
        echo 1 >"$KPARAM/enabled" 2>/dev/null
        return 0
    fi
    gpu_state
    [ "$GPU_STATE" = na ] && return 1
    # the module checks the name behind the address again before it writes
    if out=$(insmod "$KO" "addr=0x$ADDR" 2>&1); then
        rm -f "$RUN/gpu.err"
        log "gpu: on, the driver had $(cat "$KPARAM/saved" 2>/dev/null)"
        return 0
    fi
    : >"$RUN/gpu.err"
    log "gpu: insmod failed: $out"
    return 1
}

gpu_off() {
    rm -f "$RUN/gpu.err"
    [ -d "$SYSMOD/kgsl_nowait" ] || return 0
    rmmod kgsl_nowait 2>/dev/null || echo 0 >"$KPARAM/enabled" 2>/dev/null
    log "gpu: off"
}

# ------------------------------------------------------------ kvmalloc

# Whether this kernel has Android's hook into kvmalloc(); asked once per boot.
kv_hook() {
    first "$RUN/kvmalloc.hook"
    case $VAL in 0) return 1 ;; 1) return 0 ;; esac
    [ -r "$PROC/kallsyms" ] || return 0
    if grep -q " $KV_HOOK\$" "$PROC/kallsyms" 2>/dev/null; then
        echo 1 >"$RUN/kvmalloc.hook"
        return 0
    fi
    echo 0 >"$RUN/kvmalloc.hook"
    return 1
}

# KV_STATE: on, off, err or na. KV_WHY:
#   builtin  Linux 6.16 and later do not wait here in the first place
#   kernel   there is no build for this kernel series
#   hook     this kernel is without Android's hook
#   insmod   the kernel did not take the module
#   reboot   the phone went down right after the hook was switched on
# KV_SEEN, KV_CHANGED: requests of more than a page, and how many of their
# first attempts lost the wait
kv_state() {
    KV_WHY=
    KV_SEEN=
    KV_CHANGED=
    if [ -d "$KVPARAM" ]; then
        first "$KVPARAM/seen" && KV_SEEN=$VAL
        first "$KVPARAM/changed" && KV_CHANGED=$VAL
        first "$KVPARAM/enabled"
        if [ "$VAL" = 1 ]; then KV_STATE=on; else KV_STATE=off; fi
        return 0
    fi
    KV_STATE=na
    KVKO=
    [ -n "$KMAJ" ] || series
    if [ -n "$KMAJ" ] && { [ "$KMAJ" -gt 6 ] || { [ "$KMAJ" = 6 ] && [ "$KMIN" -ge 16 ]; }; }; then
        KV_WHY=builtin
        return 0
    fi
    [ -n "$KMI" ] && [ -f "$MODDIR/kmod/kvmalloc_nowait-$KMI.ko" ] && KVKO=$MODDIR/kmod/kvmalloc_nowait-$KMI.ko
    if [ -z "$KVKO" ]; then
        KV_WHY=kernel
    elif ! kv_hook; then
        KV_WHY=hook
    elif [ -f "$KV_TRIP" ]; then
        KV_STATE=err
        KV_WHY=reboot
    elif [ -f "$RUN/kvmalloc.err" ]; then
        KV_STATE=err
        KV_WHY=insmod
    else
        KV_STATE=off
    fi
}

# The hook is switched on with a note of the boot and the second, and the
# note goes once the hook has held for KV_HOLD seconds. A note from another
# boot means the phone went down in between: the switch goes off and stays
# off until someone switches it on again. Needs the settings loaded.
kv_guard() {
    [ -f "$KV_TRY" ] || return 0
    boot_id
    uptime_s
    read -r kt_boot kt_up 2>/dev/null <"$KV_TRY"
    if [ "$kt_boot" != "$BOOT" ]; then
        rm -f "$KV_TRY"
        : >"$KV_TRIP"
        KV=0
        save_conf
        log "kvmalloc: the phone went down right after the hook was switched on; left off"
        return 0
    fi
    is_num "$kt_up" || kt_up=0
    [ $((UP - kt_up)) -ge "$KV_HOLD" ] && rm -f "$KV_TRY"
    return 0
}

# A module left loaded by another version of this script does something else
# or counts something else: it goes, so that the one of this version comes.
kv_stale() {
    [ -d "$SYSMOD/kvmalloc_nowait" ] || return 1
    first "$SYSMOD/kvmalloc_nowait/version"
    [ "$VAL" != "$KV_VERSION" ]
}

kv_on() {
    rm -f "$KV_TRIP"
    if kv_stale; then
        rmmod kvmalloc_nowait 2>/dev/null || return 1
        log "kvmalloc: the module of another version is out"
    fi
    if [ -d "$KVPARAM" ]; then
        echo 1 >"$KVPARAM/enabled" 2>/dev/null
        return 0
    fi
    kv_state
    [ "$KV_STATE" = na ] && return 1
    boot_id
    uptime_s
    echo "$BOOT $UP" >"$KV_TRY"
    sync
    if out=$(insmod "$KVKO" 2>&1); then
        rm -f "$RUN/kvmalloc.err"
        log "kvmalloc: on"
        if [ "$KV_HOLD" = 0 ]; then rm -f "$KV_TRY"; else detach kvheld; fi
        return 0
    fi
    rm -f "$KV_TRY"
    : >"$RUN/kvmalloc.err"
    log "kvmalloc: insmod failed: $out"
    return 1
}

kv_off() {
    rm -f "$RUN/kvmalloc.err" "$KV_TRIP" "$KV_TRY"
    [ -d "$SYSMOD/kvmalloc_nowait" ] || return 0
    first "$KVPARAM/changed"
    rmmod kvmalloc_nowait 2>/dev/null || echo 0 >"$KVPARAM/enabled" 2>/dev/null
    log "kvmalloc: off, ${VAL:-0} requests did not wait"
}

# ------------------------------------------------------------- retired

# What a version before this one did in this boot and this one does not:
# a raised watermark goes back to the phone's own value, and the program that
# held the shader compiler is ended.
retired_undo() {
    first "$RUN/reserve.stock"
    if is_num "$VAL" && [ -f "$WSF" ]; then
        echo "$VAL" >"$WSF" 2>/dev/null
        log "reserve: retired, back to $VAL"
    fi
    first "$RUN/shaderc.pid"
    if is_num "$VAL" && grep -q 'bin/hold' "$PROC/$VAL/cmdline" 2>/dev/null; then
        $KILL -9 "$VAL" 2>/dev/null
        log "shaderc: retired, the file is let go"
    fi
    rm -f "$RUN/reserve.stock" "$RUN/shaderc.pid" "$RUN/shaderc.on" "$RUN/shaderc.err"
    # and the notes of the floors
    rm -f "$RUN/floor.start" "$RUN/floor.step" "$RUN/floor.last" "$RUN/boot.reclaimed"
    for a in $KEEP; do rm -f "$RUN/raw.$a"; done
    return 0
}

# ---------------------------------------------------------------- keep

# KIB: a byte count in KiB. The shell on Android counts in 32 bits, so the
# last three digits are dropped before any arithmetic.
kib() {
    KIB=
    case $1 in '' | *[!0-9]*) return 1 ;; esac
    case $1 in
    ?????????????*) KIB=2000000000 ;;
    ????*)
        kb_=${1%???}
        if [ "$kb_" -lt 17000000 ]; then KIB=$((kb_ * 125 / 128)); else KIB=$((kb_ / 128 * 125)); fi
        ;;
    *) KIB=0 ;;
    esac
    return 0
}

# VAL: the first line of file $1, read without starting a program
first() {
    VAL=
    [ -f "$1" ] && read -r VAL 2>/dev/null <"$1"
    return 0
}

uptime_s() {
    first "$PROC/uptime"
    UP=${VAL%%.*}
    is_num "$UP" || UP=0
}

keep_avail() {
    grep -qw memory "$CG/cgroup.controllers" 2>/dev/null
}

# G: the memory group of key $1
grp() {
    G=$CG/dejank-$1
}

# A group keeps its heap: it has no floor, and none of its anonymous memory is
# swapped out. An update hands a group over with the rule of the version
# before, a floor or all of it kept.
grp_rule() {
    grp "$1"
    [ -f "$G/memory.min" ] || return 0
    echo 0 >"$G/memory.min" 2>/dev/null
    echo 0 >"$G/memory.swap.max" 2>/dev/null
    return 0
}

# has_proc <group>: a process is in it. The kernel takes a process that ended
# off the list, so a group that still has one needs no look at the process list.
has_proc() {
    first "$1/cgroup.procs"
    [ -n "$VAL" ]
}

any_group() {
    for a in $KEEP $RETIRED; do
        [ -d "$CG/dejank-$a" ] && return 0
    done
    [ -d "$CG/dejank" ] || [ -d "$CG/dejank-sys" ]
}

# HOMEAPP: the default home app. "ask" also asks the package manager, which is
# not there yet early in boot; without it the last answer is used.
home_app() {
    HOMEAPP=
    if [ "$1" = ask ]; then
        out=$(cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME 2>/dev/null | tail -n 1)
        case $out in */*) HOMEAPP=${out%%/*} ;; esac
        case $HOMEAPP in '' | android | *[!a-zA-Z0-9._]*) HOMEAPP= ;; esac
        [ -n "$HOMEAPP" ] && echo "$HOMEAPP" >"$DATA/home"
    fi
    [ -n "$HOMEAPP" ] || HOMEAPP=$(cat "$DATA/home" 2>/dev/null)
    case $HOMEAPP in '' | *[!a-zA-Z0-9._]*) HOMEAPP=$HOME_FALLBACK ;; esac
}

# PIDS: the pids of the process behind key $1
pids_of() {
    case $1 in
    ui) PIDS=$(pidof "$SYSTEMUI" 2>/dev/null) ;;
    home)
        [ -n "$HOMEAPP" ] || home_app
        PIDS=$(pidof "$HOMEAPP" 2>/dev/null)
        ;;
    server) PIDS=$(pidof system_server 2>/dev/null) ;;
    *) PIDS= ;;
    esac
}

# OFFICIAL: 1 when this Android keeps these processes in RAM itself, 0 when it
# does not, empty while that cannot be told. Android 17 has a service for it,
# SystemMemoryBudgetManager; where it is at work it has set a floor on
# Android's own groups. The answer is kept for this build of the system.
official_check() {
    OFFICIAL=
    out=$(dumpsys system_server_dumper --name SystemMemoryBudgetManager 2>&1 | head -n 1)
    case $out in
    "No dumpable named"*) OFFICIAL=0 ;;
    '' | *"an't find service"* | *"oes not exist"*)
        # no answer: system_server is not up yet, or this Android has no such thing
        [ "$(getprop sys.boot_completed 2>/dev/null)" = 1 ] && OFFICIAL=0
        ;;
    *)
        OFFICIAL=0
        for a in system apps; do
            v=$(cat "$CG/$a/memory.min" 2>/dev/null)
            case $v in '' | 0) ;; *) OFFICIAL=1 ;; esac
        done
        ;;
    esac
    fp=$(getprop ro.build.fingerprint 2>/dev/null)
    case $fp in '' | *' '*) return 0 ;; esac
    [ -n "$OFFICIAL" ] && echo "$fp $OFFICIAL" >"$DATA/official"
    return 0
}

official_known() {
    OFFICIAL=
    fp=$(getprop ro.build.fingerprint 2>/dev/null)
    if [ -n "$fp" ] && [ -f "$DATA/official" ]; then
        read -r c_fp c_v <"$DATA/official"
        if [ "$c_fp" = "$fp" ]; then
            case $c_v in 0 | 1) OFFICIAL=$c_v && return 0 ;; esac
        fi
    fi
    official_check
}

# Makes $1 a memory group. It sits directly under the root, where what it
# keeps is its own setting: nothing from a parent, nothing shared with other
# apps. grp_rule says what that is.
grp_setup() {
    keep_avail || return 1
    if ! grep -qw memory "$CG/cgroup.subtree_control" 2>/dev/null; then
        echo +memory >"$CG/cgroup.subtree_control" 2>/dev/null
        grep -qw memory "$CG/cgroup.subtree_control" 2>/dev/null || return 1
        : >"$RUN/pin.root"
    fi
    [ -d "$1" ] || mkdir "$1" 2>/dev/null
    [ -f "$1/memory.min" ] || return 1
    return 0
}

# Sends everything in group $1 back where it came from and removes the group.
# The memory controller is switched off again once no group is left.
grp_drop() {
    if [ -d "$1" ]; then
        for q in $(cat "$1/cgroup.procs" 2>/dev/null); do
            o=$(cat "$RUN/origin.$q" 2>/dev/null)
            if [ -n "$o" ] && [ -f "$CG$o/cgroup.procs" ]; then
                echo "$q" >>"$CG$o/cgroup.procs" 2>/dev/null || echo "$q" >>"$CG/cgroup.procs" 2>/dev/null
            else
                echo "$q" >>"$CG/cgroup.procs" 2>/dev/null
            fi
            rm -f "$RUN/origin.$q"
        done
        $RMDIR "$1" 2>/dev/null
    fi
    if [ -f "$RUN/pin.root" ] && ! any_group; then
        echo -memory >"$CG/cgroup.subtree_control" 2>/dev/null
        rm -f "$RUN/pin.root"
    fi
    return 0
}

# Versions before 0.2 kept System UI and Home in one group, and a test build
# had one for system_server. Whatever is still in them goes back.
legacy_drop() {
    rm -f "$RUN/watch.pin" "$RUN/watch.sys"
    # the note one build kept of the process a floor was worked out for
    rm -f "$RUN/of.ui" "$RUN/of.home" "$RUN/of.server"
    grp_drop "$CG/dejank"
    grp_drop "$CG/dejank-sys"
    for l_d in $RETIRED; do
        rm -f "$RUN/watch.$l_d" "$RUN/raw.$l_d" "$RUN/since.$l_d" "$RUN/floored.$l_d"
        grp_drop "$CG/dejank-$l_d"
    done
}

# in_group <pid> <group>
in_group() {
    grep -qx "$1" "$2/cgroup.procs" 2>/dev/null
}

# move <pid> <group>
move() {
    o=$(sed -n 's/^0:://p' "$PROC/$1/cgroup" 2>/dev/null | head -n 1)
    case $o in '' | /dejank | /dejank-*) ;; *) echo "$o" >"$RUN/origin.$1" ;; esac
    echo "$1" >>"$2/cgroup.procs" 2>/dev/null
}

# AGE: seconds since process $1 started
age_of() {
    AGE=0
    up=$(cut -d. -f1 "$PROC/uptime" 2>/dev/null)
    st=$(cat "$PROC/$1/stat" 2>/dev/null)
    st=${st##*) }
    # shellcheck disable=SC2086
    set -- $st
    is_num "$up" && is_num "${20}" || return 0
    AGE=$((up - ${20} / 100))
}

# catch <name> <old pids> <group>: moves the next process of that name
# that is not one of the old ones, the moment it shows up; memory it gets
# before the move stays outside the group. 15 s at most.
catch() {
    c=0
    while [ "$c" -lt 150 ]; do
        for q in $(pidof "$1" 2>/dev/null); do
            case " $2 " in *" $q "*) continue ;; esac
            move "$q" "$3"
            return 0
        done
        nap
        c=$((c + 1))
    done
    return 1
}

# restart <name> <group>. Android starts System UI and Home again by itself.
restart() {
    r_old=$(pidof "$1" 2>/dev/null)
    # shellcheck disable=SC2086
    [ -n "$r_old" ] && $KILL -9 $r_old 2>/dev/null
    catch "$1" "$r_old" "$2"
}

# place <key>: brings the process behind a key into its group. An app that
# runs outside it is moved if it has only just started and restarted into the
# group otherwise; a system process is always moved as it is, so what it
# already holds stays outside.
place() {
    grp "$1"
    case $1 in
    ui | home)
        if [ "$1" = ui ]; then p_name=$SYSTEMUI; else p_name=$HOMEAPP; fi
        p_old=0
        for q in $(pidof "$p_name" 2>/dev/null); do
            in_group "$q" "$G" && continue
            age_of "$q"
            if [ "$AGE" -lt 20 ]; then move "$q" "$G"; else p_old=1; fi
        done
        [ "$p_old" = 1 ] && restart "$p_name" "$G"
        ;;
    *)
        pids_of "$1"
        for q in $PIDS; do
            in_group "$q" "$G" || move "$q" "$G"
        done
        ;;
    esac
    return 0
}

# The watcher has to outlive the command that started it. A new one takes
# over from one that is already running.
watch_start() {
    uptime_s
    # on its way: nobody takes it for gone before it has put its own name there
    echo "start $UP" >"$RUN/watch.token"
    detach watch keep
}

# A root shell that an app starts sits in that app's cgroup: Android freezes
# the group when the app leaves the screen and kills it with the app. So
# whatever is to stay goes to the top of each hierarchy, where a daemon lives.
# free_pid <pid>
free_pid() {
    for w_cg in $FREE; do
        [ -f "$w_cg/cgroup.procs" ] && echo "$1" >>"$w_cg/cgroup.procs" 2>/dev/null
    done
    # it has the CPU share of the app that started it, the one on the screen:
    # the background's is its own, or failing that nobody's
    for w_cg in $BACK; do
        if [ -f "$w_cg/system-background/cgroup.procs" ]; then
            echo "$1" >>"$w_cg/system-background/cgroup.procs" 2>/dev/null
        elif [ -f "$w_cg/cgroup.procs" ]; then
            echo "$1" >>"$w_cg/cgroup.procs" 2>/dev/null
        fi
    done
    [ -f "$PROC/$1/oom_score_adj" ] && echo -1000 >"$PROC/$1/oom_score_adj" 2>/dev/null
    return 0
}

watch_free() {
    free_pid $$
}

# Whether the watcher that holds the token is still there.
watch_runs() {
    first "$RUN/watch.token"
    case $VAL in
    "start "*)
        w_at=${VAL#start }
        uptime_s
        is_num "$w_at" && [ $((UP - w_at)) -lt 30 ]
        return
        ;;
    esac
    is_num "$VAL" || return 1
    [ -f "$PROC/$VAL/cmdline" ] || return 1
    grep -q 'dejank\.sh' "$PROC/$VAL/cmdline" 2>/dev/null
}

# A watcher that is gone is started again by whoever looks next: the app asks
# for the status every time it is opened. WATCHER: 1 when one is running.
watch_revive() {
    WATCHER=0
    [ ! -f "$PAUSE" ] && any_mark || return 0
    if watch_runs; then
        WATCHER=1
    elif [ "$REVIVE" = 1 ]; then
        log "watcher: was gone, started again"
        watch_start
        WATCHER=1
    fi
    return 0
}

any_mark() {
    [ -f "$RUN/watch.rt" ] && return 0
    for a in $KEEP; do
        [ -f "$RUN/watch.$a" ] && return 0
    done
    return 1
}

# keep_on <key> [quiet]: "quiet" leaves starting the watcher to the caller
keep_on() {
    official_known
    [ "$OFFICIAL" = 1 ] && return 1
    grp "$1"
    grp_setup "$G" || return 1
    grp_rule "$1"
    [ "$1" = home ] && home_app ask
    place "$1"
    k_in=0
    has_proc "$G" && k_in=1
    case $1:$k_in in
    ui:* | home:* | *:1) ;;
    *)
        # no such process on this phone
        grp_drop "$G"
        return 1
        ;;
    esac
    : >"$RUN/watch.$1"
    log "keep $1: on"
    [ "$2" = quiet ] || watch_start
    return 0
}

keep_off() {
    rm -f "$RUN/watch.$1"
    any_mark || rm -f "$RUN/watch.token"
    grp "$1"
    [ -d "$G" ] && log "keep $1: off"
    grp_drop "$G"
    return 0
}

keep_drop_all() {
    for d in $KEEP; do keep_off "$d"; done
    legacy_drop
}

# keep_state <key>. KS: on, wait (the group is there, its process is not in it
# yet), off, na (cannot be used here, see KEEP_WHY) or none (this phone has no
# such process). KKB: what the group holds; KHEAP: its heap, which is what is
# kept of it.
keep_state() {
    KS=off
    KKB=
    KHEAP=
    if [ -n "$KEEP_WHY" ]; then
        KS=na
        return 0
    fi
    grp "$1"
    k_found=0
    k_in=0
    if has_proc "$G"; then
        k_found=1
        k_in=1
    else
        pids_of "$1"
        for q in $PIDS; do
            k_found=1
            in_group "$q" "$G" && k_in=1
        done
    fi
    if [ ! -f "$G/memory.min" ]; then
        case $1:$k_found in ui:* | home:* | *:1) ;; *) KS=none ;; esac
        return 0
    fi
    if [ "$k_in" = 1 ]; then KS=on; else KS=wait; fi
    first "$G/memory.current"
    kib "$VAL" && KKB=$KIB
    while read -r k v; do
        [ "$k" = anon ] && kib "$v" && KHEAP=$KIB
    done 2>/dev/null <"$G/memory.stat"
    return 0
}

# ------------------------------------------------------------------ rt

# The threads that draw an animation of the system: the main thread and the
# render thread of System UI and of the home app, and the three threads of
# system_server that drive window animations. Each is made a real-time thread
# at the lowest priority, SCHED_FIFO 1, as Android makes those of the app in
# front where its own switch for that, sys.use_fifo_ui, is on. That switch
# promotes an app only while it is in front: System UI drawing the status bar
# over another app, and the home app animating while the app it opens takes
# the front, queued for a CPU behind everything else, and system_server's
# threads are never promoted. A thread they start is an ordinary one. The
# program that sets them is native/rt.c.
#
# Android sets an app it promoted back to an ordinary thread as the app leaves
# the front, so its own switch has to be off for these to stay real-time. It
# is read as system_server starts: switched off later, it is still at work
# until Android has started again. The watcher finds the threads of a process
# that has started again and sets again any that something else set back.

rt_avail() {
    [ -f "$RT_BIN" ]
}

# rt_find <key> <pid>: RT_TIDS, the threads of that process that draw
rt_find() {
    RT_TIDS=
    case $1 in
    server) r_names="android.anim android.ui android.display" ;;
    *)
        RT_TIDS=$2
        r_names=RenderThread
        ;;
    esac
    for r_t in "$PROC/$2/task"/*; do
        r_c=
        read -r r_c 2>/dev/null <"$r_t/comm" || continue
        case " $r_names " in *" $r_c "*) RT_TIDS="$RT_TIDS ${r_t##*/}" ;; esac
    done
}

# rt_is <pid> <tid>: 0 when that thread is a real-time one, 1 when it is not,
# 2 when it has ended. The policy is field 41 of its stat line.
rt_is() {
    r_s=
    read -r r_s 2>/dev/null <"$PROC/$1/task/$2/stat" || return 2
    r_s=${r_s##*) }
    # shellcheck disable=SC2086
    set -- $r_s
    [ "${39}" = 1 ]
}

# rt_key <key>: makes the threads of its process real-time. They are found
# anew for a process that is a new one, that lacks one (a render thread
# starts with the first frame), or where one has ended; what was found is
# noted as "pid tid...". RT_BACK counts those that were set back meanwhile.
rt_key() {
    r_k=$1
    pids_of "$r_k"
    r_pid=${PIDS%% *}
    # none there: the note stays until a new one is found
    [ -n "$r_pid" ] || return 0
    r_was=
    r_tids=
    [ -f "$RUN/rt.$r_k" ] && read -r r_was r_tids 2>/dev/null <"$RUN/rt.$r_k"
    r_want=2
    [ "$r_k" = server ] && r_want=3
    r_n=0
    r_gone=0
    r_off=
    r_back=
    if [ "$r_was" = "$r_pid" ]; then
        for r_t in $r_tids; do
            rt_is "$r_pid" "$r_t"
            case $? in
            0) r_n=$((r_n + 1)) ;;
            1)
                r_n=$((r_n + 1))
                r_off="$r_off $r_t"
                ;;
            *) r_gone=1 ;;
            esac
        done
    fi
    if [ "$r_was" != "$r_pid" ] || [ "$r_n" -lt "$r_want" ] || [ "$r_gone" = 1 ]; then
        rt_find "$r_k" "$r_pid"
        r_new=$RT_TIDS
        r_off=
        for r_t in $r_new; do
            rt_is "$r_pid" "$r_t" && continue
            r_off="$r_off $r_t"
            case " $r_tids " in *" $r_t "*) [ "$r_was" = "$r_pid" ] && r_back="$r_back $r_t" ;; esac
        done
        r_tids=$r_new
    else
        r_back=$r_off
    fi
    echo "$r_pid $r_tids" >"$RUN/rt.$r_k"
    [ -n "$r_off" ] || return 0
    chmod 755 "$RT_BIN" 2>/dev/null
    # shellcheck disable=SC2086
    if out=$("$RT_BIN" on $r_off 2>&1); then
        [ "$r_was" = "$r_pid" ] || log "rt $r_k: real-time, threads$r_off of $r_pid"
        # who set it back is not known here; when and which thread are
        for r_t in $r_back; do
            RT_BACK=$((RT_BACK + 1))
            first "$PROC/$r_pid/task/$r_t/comm"
            log "rt $r_k: $VAL ($r_t) had been set back to an ordinary thread, set again"
        done
        return 0
    fi
    echo "$out" >"$RUN/rt.err"
    log "rt $r_k: not set: $out"
    return 1
}

# All of them, as the watcher does every second and then every 20 s.
rt_pass() {
    RT_BACK=0
    r_ok=0
    for r_key in $RT_KEYS; do rt_key "$r_key" || r_ok=1; done
    [ "$r_ok" = 0 ] && rm -f "$RUN/rt.err"
    [ "$RT_BACK" -gt 0 ] || return "$r_ok"
    first "$RUN/rt.back"
    is_num "$VAL" || VAL=0
    echo $((VAL + RT_BACK)) >"$RUN/rt.back"
    return "$r_ok"
}

# "quiet" leaves starting the watcher to the caller.
rt_on() {
    rm -f "$RUN/rt.err"
    rt_avail || return 1
    fifo_state
    [ "$FIFO_NOW" = 1 ] && fifo_set 0
    : >"$RUN/watch.rt"
    if ! rt_pass && [ -f "$RUN/rt.err" ]; then
        rm -f "$RUN/watch.rt"
        any_mark || rm -f "$RUN/watch.token"
        return 1
    fi
    rt_count
    log "rt: on, $RT_NOW of $RT_FOUND threads"
    [ "$1" = quiet ] || watch_runs || watch_start
    return 0
}

# Only threads of a process that is still the one they were found in go back.
rt_off() {
    rm -f "$RUN/watch.rt" "$RUN/rt.err"
    for r_key in $RT_KEYS; do
        r_was=
        r_tids=
        [ -f "$RUN/rt.$r_key" ] && read -r r_was r_tids 2>/dev/null <"$RUN/rt.$r_key"
        rm -f "$RUN/rt.$r_key"
        pids_of "$r_key"
        [ -n "$r_tids" ] && [ "${PIDS%% *}" = "$r_was" ] || continue
        # shellcheck disable=SC2086
        "$RT_BIN" off $r_tids >/dev/null 2>&1
    done
    any_mark || rm -f "$RUN/watch.token"
    log "rt: off"
    return 0
}

# RT_FOUND, RT_NOW: the threads found, and how many of them are real-time
rt_count() {
    RT_FOUND=0
    RT_NOW=0
    for r_key in $RT_KEYS; do
        r_was=
        r_tids=
        [ -f "$RUN/rt.$r_key" ] && read -r r_was r_tids 2>/dev/null <"$RUN/rt.$r_key"
        for r_t in $r_tids; do
            rt_is "$r_was" "$r_t"
            r_rc=$?
            [ "$r_rc" = 2 ] && continue
            RT_FOUND=$((RT_FOUND + 1))
            [ "$r_rc" = 0 ] && RT_NOW=$((RT_NOW + 1))
        done
    done
}

# RT_STATE: on; off; restart while Android runs with its own switch on; err
# when a thread could not be set; na without the program (RT_WHY=build).
# RT_BACKS: how often something set a thread back in this boot.
rt_state() {
    RT_WHY=
    rt_count
    first "$RUN/rt.back"
    RT_BACKS=$VAL
    is_num "$RT_BACKS" || RT_BACKS=0
    if ! rt_avail; then
        RT_STATE=na
        RT_WHY=build
    elif [ -f "$RUN/rt.err" ]; then
        RT_STATE=err
    elif [ ! -f "$RUN/watch.rt" ]; then
        RT_STATE=off
    else
        fifo_state
        if [ "$FIFO_LIVE" = 1 ]; then RT_STATE=restart; else RT_STATE=on; fi
    fi
    return 0
}

# Android's own switch. FIFO_NOW: what the property says. FIFO_LIVE: what
# Android started with. FIFO_STATE: on, off, or restart while the two differ.
fifo_state() {
    FIFO_NOW=0
    [ "$(getprop "$FIFO_PROP" 2>/dev/null)" = 1 ] && FIFO_NOW=1
    FIFO_LIVE=$FIFO_NOW
    if [ -f "$FIFO_MARK" ]; then
        f_pid=
        f_live=
        read -r f_pid f_live 2>/dev/null <"$FIFO_MARK"
        pids_of server
        if [ -n "$PIDS" ] && [ "$PIDS" = "$f_pid" ]; then
            case $f_live in 0 | 1) FIFO_LIVE=$f_live ;; esac
        else
            # Android has started again since, and read the property
            rm -f "$FIFO_MARK"
        fi
    fi
    if [ "$FIFO_NOW" != "$FIFO_LIVE" ]; then
        FIFO_STATE=restart
    elif [ "$FIFO_NOW" = 1 ]; then
        FIFO_STATE=on
    else
        FIFO_STATE=off
    fi
}

# fifo_set <0|1>: the property, and a note of what Android runs with while
# that is something else
fifo_set() {
    fifo_state
    [ "$FIFO_NOW" = "$1" ] && return 0
    f_live=$FIFO_LIVE
    setprop "$FIFO_PROP" "$1" 2>/dev/null
    pids_of server
    if [ -n "$PIDS" ] && [ "$f_live" != "$1" ]; then
        echo "$PIDS $f_live" >"$FIFO_MARK"
    else
        rm -f "$FIFO_MARK"
    fi
    fifo_state
    [ "$FIFO_NOW" = "$1" ] || return 1
    if [ "$FIFO_STATE" = restart ]; then
        log "fifo: Android's own switch $1, in effect once Android starts again"
    else
        log "fifo: Android's own switch $1"
    fi
}

# ---------------------------------------------------------------- hint
#
# Qualcomm's display service asks the perf service for higher clocks on every
# frame it has the GPU compose, and waits for the answer before it goes on
# composing. Where the perf service's own configuration has that request
# switched off for the chip, the answer changes nothing, and the wait is all
# there is to it: on the Fold8, 73 ms once, as the thread that answers queued
# for a CPU. This switch turns the request off in the display service, and is
# not offered where the perf service acts on it. The display service reads its
# setting once, as it starts.

# COMP: the display service's pid, or empty
comp_pid() {
    COMP=
    for c_b in "$HW"/*display.composer-service*; do
        [ -f "$c_b" ] || continue
        COMP=$(pidof "${c_b##*/}" 2>/dev/null)
        COMP=${COMP%% *}
        [ -n "$COMP" ] && return 0
    done
    return 0
}

# HINT_USED: 1 when the perf service acts on the request on this chip, that
# is, when a configuration of it for this chip, or for every chip, is not
# switched off. Read once per boot.
hint_used() {
    first "$RUN/hint.used"
    case $VAL in 0 | 1) HINT_USED=$VAL && return 0 ;; esac
    HINT_USED=0
    h_plat=$(getprop ro.board.platform 2>/dev/null)
    for h_d in $PERF_DIRS; do
        for h_f in "$h_d"/*.xml; do
            [ -f "$h_f" ] || continue
            # one <Config .../> a line, however the file is laid out
            tr '\n\t' '  ' <"$h_f" 2>/dev/null | sed 's/<Config/\
<Config/g' | grep "Id=\"0x0*$HINT_ID\"" >"$RUN/hint.cfg" 2>/dev/null
            while read -r h_l; do
                case $h_l in *'Enable="false"'* | *'Enable="False"'* | *'Enable="0"'*) continue ;; esac
                case $h_l in
                *'Target="'*)
                    h_t=${h_l#*Target=\"}
                    h_t=${h_t%%\"*}
                    [ -z "$h_plat" ] && HINT_USED=1
                    case ",$h_t," in *",$h_plat,"*) HINT_USED=1 ;; esac
                    ;;
                *) HINT_USED=1 ;;
                esac
            done <"$RUN/hint.cfg"
        done
    done
    rm -f "$RUN/hint.cfg"
    echo "$HINT_USED" >"$RUN/hint.used"
}

# H_STOCK: the phone's own value. The one this script replaced in this boot;
# none while the property is not set; or else the one the vendor's property
# files or boot script set, where they set one value only; or else the one now.
hint_stock() {
    first "$HINT_STOCK"
    H_STOCK=$VAL
    [ -n "$H_STOCK" ] && return 0
    # not set at all: the vendor did not set it either
    [ -n "$H_NOW" ] || return 0
    for h_f in $STOCK_FILES; do
        h_v=$(sed -n -e "s/^$HINT_PROP=//p" \
            -e "s/^[[:space:]]*setprop[[:space:]][[:space:]]*$HINT_PROP[[:space:]][[:space:]]*\([^[:space:]]*\).*/\1/p" \
            "$h_f" 2>/dev/null | sort -u)
        case $h_v in *"
"*) h_v= ;; esac
        [ -n "$h_v" ] && H_STOCK=$h_v
    done
    [ -n "$H_STOCK" ] || H_STOCK=$H_NOW
    return 0
}

# Done once Qualcomm's boot script, where there is one, has set the property.
# It runs as Android starts, after the module's early script and a moment
# before the display service, which reads the property once.
hint_vendor_done() {
    [ -n "$(getprop "$HINT_PROP" 2>/dev/null)" ] || return 1
    [ -f "$HINT_SCRIPT" ] || return 0
    [ "$(getprop "init.svc.$HINT_SVC" 2>/dev/null)" = stopped ]
}

# HINT_STATE: on; off; restart while the display service runs with another
# value than the property's; na (HINT_WHY): "unused" where the display service
# does not send the request, "used" where the perf service acts on it.
# H_NOW: the property; H_LIVE: what the display service started with.
hint_state() {
    HINT_WHY=
    H_NOW=$(getprop "$HINT_PROP" 2>/dev/null)
    hint_stock
    H_LIVE=$H_NOW
    if [ -f "$HINT_MARK" ]; then
        h_pid=
        h_was=
        read -r h_pid h_was 2>/dev/null <"$HINT_MARK"
        comp_pid
        if [ -n "$COMP" ] && [ "$COMP" = "$h_pid" ]; then
            H_LIVE=$h_was
        else
            # the display service has started again since, and read the property
            rm -f "$HINT_MARK"
        fi
    fi
    if [ "$H_STOCK" != 1 ]; then
        HINT_STATE=na
        HINT_WHY=unused
        return 0
    fi
    hint_used
    if [ "$HINT_USED" = 1 ]; then
        HINT_STATE=na
        HINT_WHY=used
    elif [ "$H_NOW" != "$H_LIVE" ]; then
        HINT_STATE=restart
    elif [ "$H_NOW" = 0 ]; then
        HINT_STATE=on
    else
        HINT_STATE=off
    fi
    return 0
}

# hint_set <value>: the property, and a note of what the display service runs
# with while that is something else
hint_set() {
    [ "$H_NOW" = "$1" ] && return 0
    [ -f "$HINT_STOCK" ] || echo "$H_STOCK" >"$HINT_STOCK"
    h_live=$H_LIVE
    setprop "$HINT_PROP" "$1" 2>/dev/null
    comp_pid
    if [ -n "$COMP" ] && [ "$h_live" != "$1" ]; then
        echo "$COMP $h_live" >"$HINT_MARK"
    else
        rm -f "$HINT_MARK"
    fi
    hint_state
    [ "$H_NOW" = "$1" ] || return 1
    if [ "$HINT_STATE" = restart ]; then
        log "hint: $1, in effect once the display service starts again"
    else
        log "hint: $1"
    fi
}

hint_on() {
    hint_state
    [ "$HINT_STATE" = na ] && return 1
    hint_set 0
}

hint_off() {
    hint_state
    [ "$HINT_STATE" = na ] && return 0
    hint_set "$H_STOCK"
}

# ------------------------------------------------------------- watcher

# Keeps every process that is switched on in its group, and the threads that
# draw real-time. It looks five times a second for its first three minutes,
# the threads once a second, and at both every 20 s after that; a look at a
# group that has its process starts no program. At boot it also sets the
# groups up, early enough to catch System UI and Home as they start. "keep" is
# how a switch or an update starts it: it only looks after what is there, and
# applies nothing.
watch() {
    load_conf
    [ ! -f "$PAUSE" ] || return 0
    watch_free
    if [ "$1" != keep ]; then
        # only once it is known whether this Android does the same itself
        official_known
        o_wait=0
        while [ -z "$OFFICIAL" ] && [ "$o_wait" -lt "${OFFICIAL_WAIT:-300}" ]; do
            sleep 1
            official_check
            o_wait=$((o_wait + 1))
        done
        if [ "$OFFICIAL" = 1 ]; then
            keep_drop_all
        else
            home_app
            for d in $KEEP; do
                wanted "$d" || continue
                grp "$d"
                grp_setup "$G" || continue
                grp_rule "$d"
                : >"$RUN/watch.$d"
                place "$d"
            done
            legacy_drop
        fi
        if [ "$RT" = 1 ] && rt_avail; then : >"$RUN/watch.rt"; fi
    fi
    any_mark || return 0
    token=$$
    echo "$token" >"$RUN/watch.token"
    log "watcher: started"
    home_app
    for d in $KEEP; do
        [ -f "$RUN/watch.$d" ] || continue
        # an update hands its groups over as the version before had them
        grp_rule "$d"
    done
    w_left=${WATCH_ROUNDS:-900}
    w_slow=0
    w_home=0
    i=0
    while first "$RUN/watch.token" && [ "$VAL" = "$token" ]; do
        any_mark || return 0
        for d in $KEEP; do
            [ -f "$RUN/watch.$d" ] || continue
            # only the two apps start during boot; the rest is looked at every 20 s
            case $d:$w_left in ui:* | home:* | *:0) ;; *) [ $((i % 25)) = 0 ] || continue ;; esac
            grp "$d"
            [ -f "$G/cgroup.procs" ] || continue
            if has_proc "$G"; then
                # unless another app has become the home app
                [ "$d:$w_home" = home:1 ] || continue
            fi
            pids_of "$d"
            for q in $PIDS; do
                in_group "$q" "$G" || move "$q" "$G"
            done
        done
        w_home=0
        # a thread that could not be set is left to the next switch
        if [ -f "$RUN/watch.rt" ] && [ ! -f "$RUN/rt.err" ]; then
            case $w_left:$((i % 5)) in 0:* | *:0) rt_pass ;; esac
        fi
        if [ "$w_left" -gt 0 ]; then
            i=$((i + 1))
            w_left=$((w_left - 1))
            sleep "${WATCH_FAST:-0.2}" 2>/dev/null || sleep 1
        else
            [ -n "$WATCH_ONCE" ] && return 0
            sleep 20
            # the default home app can change; asked every five minutes
            w_slow=$((w_slow + 1))
            if [ $((w_slow % 15)) = 0 ]; then
                w_old=$HOMEAPP
                home_app ask
                [ "$HOMEAPP" = "$w_old" ] || w_home=1
            fi
        fi
    done
}

# After an update the watcher of the new version takes over from the one that
# is running; nothing is restarted and no switch changes.
takeover() {
    [ ! -f "$PAUSE" ] || return 0
    load_conf
    retired_undo
    if [ "$KV" = 1 ] && kv_stale; then kv_on; fi
    legacy_drop
    any_mark || return 0
    watch_start
}

# ------------------------------------------------------------ commands

# "boot" leaves what is kept in RAM to the watcher, which service.sh starts
# before this.
apply() {
    load_conf
    kv_guard
    retired_undo
    if [ "$HINT" = 1 ]; then hint_on; fi
    if [ "$GPU" = 1 ]; then gpu_on; fi
    if [ "$KV" = 1 ]; then kv_on; fi
    if [ "$1" = boot ]; then
        if [ "$RT" = 1 ]; then rt_on quiet; fi
        return 0
    fi
    official_check
    [ -n "$OFFICIAL" ] || official_known
    if [ "$OFFICIAL" = 1 ]; then
        keep_drop_all
    else
        # a watcher of an older version would put the apps back into its own group
        any_group && echo stop >"$RUN/watch.token"
        for d in $KEEP; do
            if wanted "$d"; then keep_on "$d" quiet; fi
        done
        legacy_drop
    fi
    # after the restarts: the threads of the new processes
    if [ "$RT" = 1 ]; then rt_on quiet; fi
    any_mark && watch_start
    return 0
}

status() {
    load_conf
    kv_guard
    watch_revive
    gpu_state
    kv_state
    rt_state
    hint_state
    official_known
    KEEP_WHY=
    keep_avail || KEEP_WHY=controller
    [ "$OFFICIAL" = 1 ] && KEEP_WHY=official
    paused=0
    [ -f "$PAUSE" ] && paused=1
    echo "api=9"
    echo "version=$(sed -n 's/^version=//p' "$MODDIR/module.prop" 2>/dev/null)"
    echo "build=$(sed -n 's/^versionCode=//p' "$MODDIR/module.prop" 2>/dev/null)"
    echo "paused=$paused"
    echo "rt=$RT"
    echo "rt_state=$RT_STATE"
    echo "rt_why=$RT_WHY"
    echo "rt_found=$RT_FOUND"
    echo "rt_now=$RT_NOW"
    echo "rt_back=$RT_BACKS"
    echo "hint=$HINT"
    echo "hint_state=$HINT_STATE"
    echo "hint_why=$HINT_WHY"
    echo "gpu=$GPU"
    echo "gpu_state=$GPU_STATE"
    echo "gpu_why=$GPU_WHY"
    echo "gpu_was=$GPU_WAS"
    echo "gpu_series=$KMI"
    echo "kvmalloc=$KV"
    echo "kvmalloc_state=$KV_STATE"
    echo "kvmalloc_why=$KV_WHY"
    echo "kvmalloc_seen=$KV_SEEN"
    echo "kvmalloc_changed=$KV_CHANGED"
    echo "watcher=$WATCHER"
    echo "keep_why=$KEEP_WHY"
    home_app
    echo "home_app=$HOMEAPP"
    for d in $KEEP; do
        eval "w=\$K_$d"
        keep_state "$d"
        echo "$d=$w"
        echo "${d}_state=$KS"
        echo "${d}_kb=$KKB"
        echo "${d}_heap_kb=$KHEAP"
    done
}

mkdir -p "$DATA" "$RUN" 2>/dev/null

case $1 in
status) status ;;
set)
    load_conf
    kv_guard
    case $3 in 0 | 1) ;; *) echo "error=value" && exit 1 ;; esac
    case $2 in
    rt) RT=$3 && fn=rt ;;
    hint) HINT=$3 && fn=hint ;;
    gpu) GPU=$3 && fn=gpu ;;
    kvmalloc) KV=$3 && fn=kv ;;
    ui | home | server) eval "K_$2=\$3" && fn="keep" ;;
    *) echo "error=name" && exit 1 ;;
    esac
    save_conf
    if [ "$3" = 1 ]; then fn=${fn}_on; else fn=${fn}_off; fi
    if [ "$fn" = keep_on ] || [ "$fn" = keep_off ]; then set -- "$2"; else set --; fi
    if "$fn" "$@"; then echo "ok=1"; else echo "error=failed" && exit 1; fi
    ;;
apply)
    apply "$2"
    echo "ok=1"
    ;;
resume)
    rm -f "$PAUSE" "$GUARD"
    log "resumed"
    apply
    echo "ok=1"
    ;;
early)
    # before Android starts: what its services read only once, as they start
    load_conf
    [ -f "$PAUSE" ] && exit 0
    if [ "$HINT" = 1 ]; then
        if hint_vendor_done; then hint_on; else detach hintwait; fi
    fi
    exit 0
    ;;
hintwait)
    # until the vendor has set the property, then before the display service reads it
    w=0
    while ! hint_vendor_done && [ "$w" -lt "$HINT_WAIT" ]; do
        sleep "$HINT_POLL" 2>/dev/null || sleep 1
        w=$((w + 1))
    done
    hint_on
    ;;
soft)
    hint_state
    comp_pid
    if [ "$HINT_STATE" = restart ] && [ -n "$COMP" ]; then
        log "the display service is started again, and Android with it"
        detach softnow "$COMP"
    else
        log "Android is started again"
        detach softnow
    fi
    echo "ok=1"
    ;;
softnow)
    # after the caller has its answer
    sleep "$SOFT_AFTER" 2>/dev/null
    if is_num "$2" && [ -d "$PROC/$2" ]; then
        # the display service: Android's own services start again after it, in their order
        $KILL -TERM "$2" 2>/dev/null
    else
        am restart >/dev/null 2>&1
    fi
    ;;
watch) watch "$2" ;;
takeover) takeover ;;
kvheld)
    # the hook has held: the note of its start can go
    sleep "$KV_HOLD" 2>/dev/null
    rm -f "$KV_TRY"
    ;;
guard)
    # A start that never reached "settled" (the phone went down while the
    # fixes were being applied) pauses the module instead of trying again.
    boot_id
    if [ -f "$GUARD" ] && [ "$(cat "$GUARD" 2>/dev/null)" != "$BOOT" ]; then
        : >"$PAUSE"
        rm -f "$GUARD"
        log "paused: the last start did not finish"
    fi
    [ -f "$PAUSE" ] && exit 1
    echo "$BOOT" >"$GUARD"
    sync
    ;;
settled) rm -f "$GUARD" ;;
log) tail -n "${2:-50}" "$LOG" 2>/dev/null ;;
*)
    echo "usage: dejank.sh status | set <rt|hint|gpu|kvmalloc|ui|home|server> <0|1> | apply | resume | soft | log [lines]"
    exit 1
    ;;
esac
