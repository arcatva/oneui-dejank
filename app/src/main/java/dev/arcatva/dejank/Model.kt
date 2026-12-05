package dev.arcatva.dejank

import java.util.Locale

/** The version of dejank.sh's status output this app understands. */
const val EXPECTED_API = 7

enum class ThemeChoice(val label: Int) {
    DARK(R.string.theme_dark),
    SYSTEM(R.string.theme_system),
    LIGHT(R.string.theme_light),
    ;

    companion object {
        /** The saved name, or [DARK] for nothing saved or anything unknown. */
        fun parse(name: String?): ThemeChoice = entries.firstOrNull { it.name == name } ?: DARK
    }
}

enum class FixState {
    ON,
    OFF,

    /** Set, and in effect once Android has started again; switched off, at work until then. */
    RESTART,

    /** Cannot work on this device. */
    NA,

    /** Was tried and failed. */
    ERR,
    ;

    companion object {
        fun parse(text: String?): FixState = when (text) {
            "on" -> ON
            "restart" -> RESTART
            "na" -> NA
            "err" -> ERR
            else -> OFF
        }
    }
}

/** How a state is coloured. */
enum class Tone { GOOD, IDLE, WAITING, BAD }

/** Text that lives in the resources: [id] filled in with [args]. With a [quantity], [id] is a plural. */
data class Line(val id: Int, val args: List<Any> = emptyList(), val quantity: Int? = null)

fun lineOf(id: Int, vararg args: Any): Line = Line(id, args.toList())

/** A plural: [quantity] picks the form and is its first argument. */
fun countOf(id: Int, quantity: Int, vararg args: Any): Line = Line(id, listOf<Any>(quantity) + args, quantity)

/**
 * The fixes that are one switch each. [key] is the name dejank.sh knows each
 * by; [role] is the line under its name.
 */
enum class Fix(val key: String, val title: Int, val role: Int) {
    /** Android's own switch for the threads that draw the app in front. */
    FIFO("fifo", R.string.fifo_title, R.string.fifo_role),
    GPU("gpu", R.string.gpu_title, R.string.gpu_role),
    KVMALLOC("kvmalloc", R.string.kvmalloc_title, R.string.kvmalloc_role),
    RESERVE("reserve", R.string.reserve_title, R.string.reserve_role),

    /** A file of the GPU driver held in RAM. Its switch is on the screen of what is kept. */
    SHADERC("shaderc", R.string.shaderc_title, R.string.shaderc_role),
}

/**
 * A process that can be kept in RAM, each with a switch of its own. An app
 * [restarts] once into its memory group; a system process is moved as it is.
 */
enum class Keep(val key: String, val restarts: Boolean, val title: Int, val role: Int) {
    UI("ui", true, R.string.keep_ui, R.string.keep_ui_role),
    HOME("home", true, R.string.keep_home, R.string.keep_home_role),
    SERVER("server", false, R.string.keep_server, R.string.keep_server_role),
}

enum class KeepState {
    ON,

    /** The memory group is there, the process is not in it yet. */
    WAIT,
    OFF,

    /** Nothing can be kept on this phone, see [Status.keepWhy]. */
    NA,

    /** This phone has no such process. */
    NONE,
    ;

    companion object {
        fun parse(text: String?): KeepState = when (text) {
            "on" -> ON
            "wait" -> WAIT
            "na" -> NA
            "none" -> NONE
            else -> OFF
        }
    }
}

data class Kept(
    val wanted: Boolean = false,
    val state: KeepState = KeepState.OFF,
    /** What the memory group holds. */
    val kb: Long? = null,
    /** Its floor, or its heap where it keeps that. Null while the process settles and everything is kept. */
    val minKb: Long? = null,
    /** What is kept of it: "heap", none of which is swapped out, or "floor", below which nothing is reclaimed. */
    val rule: String = "",
) {
    val active: Boolean get() = state == KeepState.ON || state == KeepState.WAIT

    /** What is kept right now. */
    val keptKb: Long? get() = minKb ?: kb
}

/**
 * What the first screen lists. Each opens a screen with a switch for each of
 * its [fixes] and one sentence [about] them; [promise] says in a few words what
 * it is for.
 */
enum class Group(val title: Int, val icon: Int, val promise: Int, val about: Int, val fixes: List<Fix>) {
    THREAD(R.string.group_thread, R.drawable.ic_thread, R.string.thread_promise, R.string.thread_about, listOf(Fix.FIFO)),

    /** The processes of [Keep], and one fix. */
    KEEP(R.string.group_keep, R.drawable.ic_keep, R.string.keep_promise, R.string.keep_about, listOf(Fix.SHADERC)),
    ALLOC(
        R.string.group_alloc,
        R.drawable.ic_gpu,
        R.string.alloc_promise,
        R.string.alloc_about,
        listOf(Fix.GPU, Fix.KVMALLOC, Fix.RESERVE),
    ),
}

/** What `dejank.sh status` reported. */
data class Status(
    val api: Int,
    val version: String,
    val build: Int,
    /** The last start did not finish, so the module applies nothing until resumed. */
    val paused: Boolean,
    val wanted: Map<Fix, Boolean>,
    val states: Map<Fix, FixState>,
    val gpuWhy: String = "",
    /** The kernel series of this phone, e.g. android16-6.12; empty outside the series. */
    val gpuSeries: String = "",
    /** Why the hook into kvmalloc is not on: "builtin", "kernel", "hook", "insmod", "reboot", or empty. */
    val kvmallocWhy: String = "",
    /** Why nothing can be kept in RAM here: "official" (Android does it itself), "controller", or empty. */
    val keepWhy: String = "",
    /** Why the shader compiler cannot be held: "file" (no such library here), "build", "start", or empty. */
    val shadercWhy: String = "",
    /** What is held of it. */
    val shadercKb: Long? = null,
    val kept: Map<Keep, Kept> = emptyMap(),
) {
    fun wanted(fix: Fix): Boolean = wanted[fix] == true

    fun state(fix: Fix): FixState = states[fix] ?: FixState.OFF

    fun kept(keep: Keep): Kept = kept[keep] ?: Kept()

    /** Switched on but not in effect, as after installing or after a reboot the module did not see. */
    fun pending(fix: Fix): Boolean = wanted(fix) && state(fix) == FixState.OFF

    fun pending(keep: Keep): Boolean = kept(keep).let { it.wanted && it.state == KeepState.OFF }

    val keepPending: Boolean get() = Keep.entries.any { pending(it) }

    val anyPending: Boolean get() = !paused && (Fix.entries.any { pending(it) } || keepPending)

    /** Android has to start again before the real-time threads are as their switch says. */
    val needsRestart: Boolean get() = !paused && state(Fix.FIFO) == FixState.RESTART

    /** At work right now. One that waits for a restart is at work only if it was switched off. */
    fun active(fix: Fix): Boolean = when (state(fix)) {
        FixState.ON -> true
        FixState.RESTART -> !wanted(fix)
        FixState.OFF, FixState.NA, FixState.ERR -> false
    }

    private val shadercOn: Boolean get() = state(Fix.SHADERC) == FixState.ON

    /** Applying would restart System UI or the home app. */
    val applyRestarts: Boolean get() = Keep.entries.any { it.restarts && pending(it) }

    /** Everything that is kept in RAM right now: the processes and the shader compiler. */
    val keptKb: Long
        get() = Keep.entries.sumOf { k -> kept(k).let { if (it.active) it.keptKb ?: 0L else 0L } } +
            (if (shadercOn) shadercKb ?: 0L else 0L)

    /** How many processes are kept. */
    val keptCount: Int get() = Keep.entries.count { kept(it).active }

    /** How many switches of a group are at work. */
    fun count(group: Group): Int = group.fixes.count { active(it) } + (if (group == Group.KEEP) keptCount else 0)

    /** A fix of this group was switched on and the phone would not have it. */
    private fun failed(group: Group): Boolean = group.fixes.any { wanted(it) && state(it) == FixState.ERR }

    /** How many switches are at work in all. */
    val working: Int get() = Group.entries.sumOf { count(it) }

    fun tone(fix: Fix): Tone = when (state(fix)) {
        FixState.ON -> Tone.GOOD
        FixState.RESTART -> Tone.WAITING
        FixState.ERR -> Tone.BAD
        FixState.NA -> Tone.IDLE
        FixState.OFF -> if (wanted(fix)) Tone.WAITING else Tone.IDLE
    }

    fun tone(keep: Keep): Tone = kept(keep).let {
        when (it.state) {
            KeepState.ON -> Tone.GOOD
            KeepState.WAIT -> Tone.WAITING
            KeepState.OFF -> if (it.wanted) Tone.WAITING else Tone.IDLE
            KeepState.NA, KeepState.NONE -> Tone.IDLE
        }
    }

    /** What is wrong with a fix or what it waits for. Null when it is simply on or off. */
    fun note(fix: Fix): Line? = when (state(fix)) {
        FixState.ON -> null
        FixState.OFF -> if (wanted(fix)) lineOf(R.string.not_applied) else null
        FixState.RESTART -> lineOf(R.string.restart_needed)
        FixState.ERR -> lineOf(
            when {
                fix == Fix.KVMALLOC && kvmallocWhy == "reboot" -> R.string.kvmalloc_err_reboot
                fix == Fix.GPU || fix == Fix.KVMALLOC -> R.string.gpu_err
                else -> R.string.failed
            },
        )
        FixState.NA -> when (fix) {
            Fix.FIFO -> lineOf(R.string.not_supported)
            Fix.RESERVE -> lineOf(R.string.reserve_na)
            Fix.GPU -> when (gpuWhy) {
                "driver" -> lineOf(R.string.gpu_na_driver)
                "setting" -> lineOf(R.string.gpu_na_setting)
                else -> noBuild()
            }
            Fix.KVMALLOC -> when (kvmallocWhy) {
                "builtin" -> lineOf(R.string.kvmalloc_na_builtin)
                "hook" -> lineOf(R.string.reserve_na)
                else -> noBuild()
            }
            Fix.SHADERC -> lineOf(if (shadercWhy == "file") R.string.kept_none else R.string.not_supported)
        }
    }

    /** Beside the switch of the shader compiler: what is held of it, or why nothing is. */
    fun shadercValue(): Line? =
        if (shadercOn) shadercKb?.let { lineOf(R.string.plain, size(it)) } else note(Fix.SHADERC)

    /** There is no kernel module for this phone's kernel. */
    private fun noBuild(): Line =
        if (gpuSeries.isEmpty()) lineOf(R.string.gpu_na_kernel) else lineOf(R.string.gpu_na_series, gpuSeries)

    /** Next to a process's switch: how much of it is kept, or what it waits for. Null when there is nothing to say. */
    fun value(keep: Keep): Line? {
        val k = kept(keep)
        return when (k.state) {
            KeepState.ON -> k.keptKb?.let { lineOf(R.string.plain, size(it)) }
            KeepState.WAIT -> lineOf(R.string.kept_wait)
            KeepState.NONE -> lineOf(R.string.kept_none)
            // why is said once, above the switches
            KeepState.NA -> null
            KeepState.OFF -> if (k.wanted) lineOf(R.string.not_applied) else null
        }
    }

    /**
     * Over that number: what it is, a heap or a floor. Null while the process
     * settles and everything is kept, and where the module does not say.
     */
    fun rule(keep: Keep): Line? {
        val k = kept(keep)
        if (k.state != KeepState.ON || k.minKb == null) return null
        return when (k.rule) {
            "heap" -> lineOf(R.string.kept_heap)
            "floor" -> lineOf(R.string.kept_floor)
            else -> null
        }
    }

    /** Why nothing can be kept in RAM on this phone. */
    fun keepReason(): Line =
        lineOf(if (keepWhy == "official") R.string.keep_na_official else R.string.keep_na_controller)

    private fun short(fix: Fix): Line = when (state(fix)) {
        FixState.ON -> lineOf(R.string.on)
        FixState.OFF -> lineOf(if (wanted(fix)) R.string.not_applied else R.string.off)
        FixState.RESTART -> lineOf(R.string.restart_needed)
        FixState.ERR -> lineOf(R.string.failed)
        FixState.NA -> lineOf(if (fix == Fix.GPU && gpuWhy == "setting") R.string.not_needed else R.string.not_supported)
    }

    /** What the first screen says beside a group: a word, how much is kept, or how many switches are on. */
    fun short(group: Group): Line = when (group) {
        Group.THREAD -> short(Fix.FIFO)
        Group.KEEP -> when {
            count(group) > 0 -> lineOf(R.string.plain, size(keptKb))
            failed(group) -> lineOf(R.string.failed)
            pending(Fix.SHADERC) || keepPending -> lineOf(R.string.not_applied)
            keepWhy == "official" -> lineOf(R.string.built_in)
            keepWhy.isNotEmpty() -> lineOf(R.string.not_supported)
            else -> lineOf(R.string.off)
        }
        Group.ALLOC -> when {
            failed(group) -> lineOf(R.string.failed)
            count(group) > 0 -> countOf(R.plurals.switches_on, count(group))
            group.fixes.any { pending(it) } -> lineOf(R.string.not_applied)
            else -> short(group.fixes.first())
        }
    }

    fun tone(group: Group): Tone = when (group) {
        Group.THREAD -> tone(Fix.FIFO)
        Group.KEEP -> when {
            count(group) > 0 -> Tone.GOOD
            failed(group) -> Tone.BAD
            pending(Fix.SHADERC) || keepPending -> Tone.WAITING
            else -> Tone.IDLE
        }
        Group.ALLOC -> when {
            failed(group) -> Tone.BAD
            count(group) > 0 -> Tone.GOOD
            group.fixes.any { pending(it) } -> Tone.WAITING
            else -> Tone.IDLE
        }
    }
}

/** A memory size the way people say it: 780 MB, 1.6 GB. */
fun size(kb: Long): String {
    val mb = (kb + 512) / 1024
    return if (mb < 1000) "$mb MB" else String.format(Locale.US, "%.1f GB", kb / 1048576.0)
}

/** Parses the key=value lines of `dejank.sh status`. Null when the text is not that. */
fun parseStatus(text: String): Status? {
    val map = HashMap<String, String>()
    for (line in text.lineSequence()) {
        val i = line.indexOf('=')
        if (i > 0) map[line.substring(0, i)] = line.substring(i + 1).trim()
    }
    val api = map["api"]?.toIntOrNull() ?: return null
    return Status(
        api = api,
        version = map["version"].orEmpty(),
        build = map["build"]?.toIntOrNull() ?: 0,
        paused = map["paused"] == "1",
        wanted = Fix.entries.associateWith { map[it.key] == "1" },
        states = Fix.entries.associateWith { FixState.parse(map[it.key + "_state"]) },
        gpuWhy = map["gpu_why"].orEmpty(),
        gpuSeries = map["gpu_series"].orEmpty(),
        kvmallocWhy = map["kvmalloc_why"].orEmpty(),
        keepWhy = map["keep_why"].orEmpty(),
        shadercWhy = map["shaderc_why"].orEmpty(),
        shadercKb = map["shaderc_kb"]?.toLongOrNull(),
        kept = Keep.entries.associateWith { keep ->
            Kept(
                wanted = map[keep.key] == "1",
                state = KeepState.parse(map[keep.key + "_state"]),
                kb = map[keep.key + "_kb"]?.toLongOrNull(),
                // "max" while the process settles: no floor yet, everything is kept
                minKb = map[keep.key + "_min_kb"]?.toLongOrNull(),
                rule = map[keep.key + "_rule"].orEmpty(),
            )
        },
    )
}
