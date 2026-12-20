package dev.arcatva.dejank

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ModelTest {
    private fun status(vararg change: Pair<String, String>): Status {
        val map = linkedMapOf(
            "api" to "9", "version" to "v0.2.0", "build" to "4", "paused" to "0",
            "rt" to "1", "rt_state" to "on", "rt_why" to "", "rt_found" to "7", "rt_now" to "7", "rt_back" to "0",
            "hint" to "1", "hint_state" to "on", "hint_why" to "",
            "gpu" to "1", "gpu_state" to "on", "gpu_why" to "", "gpu_was" to "2",
            "kvmalloc" to "0", "kvmalloc_state" to "off", "kvmalloc_why" to "", "kvmalloc_seen" to "", "kvmalloc_changed" to "",
            "keep_why" to "",
            "ui" to "1", "ui_state" to "on", "ui_kb" to "861184", "ui_heap_kb" to "798720",
            "home" to "1", "home_state" to "on", "home_kb" to "824320", "home_heap_kb" to "559104",
            "server" to "0", "server_state" to "off", "server_kb" to "", "server_heap_kb" to "",
        )
        change.forEach { (k, v) -> map[k] = v }
        return parseStatus(map.entries.joinToString("\n") { "${it.key}=${it.value}" })!!
    }

    private val fresh = arrayOf(
        "rt_state" to "off", "rt_found" to "0", "rt_now" to "0",
        "hint_state" to "off",
        "gpu_state" to "off", "gpu_was" to "",
        "ui_state" to "off", "ui_kb" to "", "ui_heap_kb" to "",
        "home_state" to "off", "home_kb" to "", "home_heap_kb" to "",
    )

    @Test
    fun `text that is not a status is rejected`() {
        assertNull(parseStatus(""))
        assertNull(parseStatus("sh: dejank.sh: not found"))
    }

    @Test
    fun `sizes read the way people say them`() {
        assertEquals("780 MB", size(798720))
        assertEquals("1.3 GB", size(1357824))
        assertEquals("10.8 GB", size(11351040))
        assertEquals("0 MB", size(0))
    }

    @Test
    fun `everything that is on by default is working`() {
        val s = status()
        // the threads, the display service's request, one switch of the allocation group and two processes
        assertEquals(5, s.working)
        assertEquals(2, s.count(Group.THREAD))
        assertEquals(1, s.count(Group.ALLOC))
        assertEquals(2, s.count(Group.KEEP))
        assertFalse(s.anyPending)
        assertFalse(s.needsRestart)
        // on and working: nothing to add to the switch
        Fix.entries.forEach { assertNull(s.note(it)) }
        assertEquals(countOf(R.plurals.switches_on, 1), s.short(Group.ALLOC))
        assertEquals(Tone.GOOD, s.tone(Group.ALLOC))
        assertEquals(countOf(R.plurals.switches_on, 2), s.short(Group.THREAD))
        assertEquals(Tone.GOOD, s.tone(Group.THREAD))
        // the heaps of System UI and the home app: 780 MB and 546 MB
        assertEquals(1357824L, s.keptKb)
        assertEquals(2, s.keptCount)
        assertEquals(lineOf(R.string.plain, "1.3 GB"), s.short(Group.KEEP))
        assertEquals(lineOf(R.string.plain, "780 MB"), s.value(Keep.UI))
        assertEquals(Tone.GOOD, s.tone(Keep.UI))
        assertNull(s.value(Keep.SERVER))
        assertEquals(Tone.IDLE, s.tone(Keep.SERVER))
    }

    @Test
    fun `the switch of the threads says how many are real-time`() {
        assertEquals(countOf(R.plurals.rt_threads, 7), status().rtSummary())
        assertEquals(countOf(R.plurals.rt_threads, 5), status("rt_now" to "5").rtSummary())
        // none found yet, or not at work: what the switch does is said instead
        assertNull(status("rt_found" to "0", "rt_now" to "0").rtSummary())
        assertNull(status(*fresh).rtSummary())
        // nothing set them back
        assertNull(status().rtBackNote())
        assertEquals(countOf(R.plurals.rt_back, 3), status("rt_back" to "3").rtBackNote())
    }

    @Test
    fun `Android's own switch is still at work until it starts again`() {
        val s = status("rt_state" to "restart")
        assertTrue(s.needsRestart)
        // the threads are set all the same
        assertTrue(s.active(Fix.RT))
        assertEquals(2, s.count(Group.THREAD))
        assertEquals(countOf(R.plurals.rt_threads, 7), s.rtSummary())
        assertEquals(lineOf(R.string.restart_needed), s.note(Fix.RT))
        assertEquals(lineOf(R.string.restart_needed), s.short(Group.THREAD))
        assertEquals(Tone.WAITING, s.tone(Group.THREAD))
        assertFalse(s.anyPending)
        // a paused module asks for nothing
        assertFalse(status("paused" to "1", "rt_state" to "restart").needsRestart)
    }

    @Test
    fun `the display service reads its setting as it starts`() {
        val s = status("hint_state" to "restart")
        assertTrue(s.needsRestart)
        assertTrue(s.active(Fix.HINT))
        assertEquals(lineOf(R.string.restart_needed), s.note(Fix.HINT))
        assertEquals(lineOf(R.string.restart_needed), s.short(Group.THREAD))
        assertEquals(Tone.WAITING, s.tone(Group.THREAD))
        assertFalse(s.anyPending)
    }

    @Test
    fun `the display service's request is left alone where it is not sent or is used`() {
        val unused = status("hint_state" to "na", "hint_why" to "unused")
        assertEquals(lineOf(R.string.hint_na_unused), unused.note(Fix.HINT))
        assertEquals(Tone.IDLE, unused.tone(Fix.HINT))
        assertFalse(unused.pending(Fix.HINT))
        assertEquals(1, unused.count(Group.THREAD))
        val used = status("hint_state" to "na", "hint_why" to "used")
        assertEquals(lineOf(R.string.hint_na_used), used.note(Fix.HINT))
        val nothing = status("rt" to "0", "rt_state" to "off", "hint_state" to "na", "hint_why" to "unused")
        assertEquals(lineOf(R.string.off), nothing.short(Group.THREAD))
    }

    @Test
    fun `threads that could not be set, and a build without the program`() {
        val failed = status("rt_state" to "err")
        assertEquals(lineOf(R.string.failed), failed.note(Fix.RT))
        assertEquals(Tone.BAD, failed.tone(Group.THREAD))
        assertEquals(lineOf(R.string.failed), failed.short(Group.THREAD))
        assertEquals(1, failed.count(Group.THREAD))
        val none = status("rt_state" to "na", "rt_why" to "build", "hint_state" to "na", "hint_why" to "used")
        assertEquals(lineOf(R.string.not_supported), none.note(Fix.RT))
        assertEquals(lineOf(R.string.not_supported), none.short(Group.THREAD))
        assertEquals(Tone.IDLE, none.tone(Group.THREAD))
        assertFalse(none.anyPending)
    }

    @Test
    fun `a plural carries its count as the first argument`() {
        val line = countOf(R.plurals.kept_items, 1)
        assertEquals(1, line.quantity)
        assertEquals(listOf<Any>(1), line.args)
        assertEquals(listOf<Any>(3, "x"), countOf(R.plurals.switches_on, 3, "x").args)
    }

    @Test
    fun `right after installing nothing is in effect`() {
        val s = status(*fresh)
        assertEquals(0, s.working)
        assertTrue(s.anyPending)
        assertTrue(s.applyRestarts)
        listOf(Fix.RT, Fix.HINT, Fix.GPU).forEach {
            assertEquals(lineOf(R.string.not_applied), s.note(it))
            assertEquals(Tone.WAITING, s.tone(it))
        }
        // off unless someone switches it on
        assertNull(s.note(Fix.KVMALLOC))
        assertEquals(Tone.IDLE, s.tone(Fix.KVMALLOC))
        assertEquals(lineOf(R.string.not_applied), s.short(Group.ALLOC))
        assertEquals(Tone.WAITING, s.tone(Group.ALLOC))
        assertEquals(lineOf(R.string.not_applied), s.short(Group.THREAD))
        assertEquals(lineOf(R.string.not_applied), s.value(Keep.HOME))
        assertEquals(lineOf(R.string.not_applied), s.short(Group.KEEP))
        assertEquals(Tone.WAITING, s.tone(Group.KEEP))
        // what is switched off is not waiting for anything
        assertFalse(s.pending(Keep.SERVER))
        assertNull(s.value(Keep.SERVER))
    }

    @Test
    fun `a system process is moved, so applying it restarts nothing`() {
        val s = status(*fresh, "ui" to "0", "home" to "0", "server" to "1")
        assertTrue(s.anyPending)
        assertFalse(s.applyRestarts)
    }

    @Test
    fun `system_server keeps its heap as the apps do`() {
        val s = status("server" to "1", "server_state" to "on", "server_kb" to "460800", "server_heap_kb" to "150528")
        assertEquals(lineOf(R.string.plain, "147 MB"), s.value(Keep.SERVER))
        assertEquals(3, s.count(Group.KEEP))
        assertEquals(1357824L + 150528L, s.keptKb)
        // without the heap reported, what the group holds
        assertEquals(lineOf(R.string.plain, "841 MB"), status("ui_heap_kb" to "").value(Keep.UI))
    }

    @Test
    fun `a process that is not in its group yet`() {
        val waiting = status("home_state" to "wait", "home_kb" to "", "home_heap_kb" to "")
        assertEquals(lineOf(R.string.kept_wait), waiting.value(Keep.HOME))
        assertEquals(Tone.WAITING, waiting.tone(Keep.HOME))
        assertEquals(2, waiting.keptCount)
    }

    @Test
    fun `a phone without one of the processes`() {
        val s = status("server_state" to "none")
        assertEquals(lineOf(R.string.kept_none), s.value(Keep.SERVER))
        assertFalse(s.pending(Keep.SERVER))
    }

    @Test
    fun `Android that keeps them in RAM itself`() {
        val s = status(
            "keep_why" to "official",
            "ui_state" to "na", "home_state" to "na", "server_state" to "na",
            "ui_kb" to "", "ui_heap_kb" to "", "home_kb" to "", "home_heap_kb" to "",
        )
        assertEquals(lineOf(R.string.built_in), s.short(Group.KEEP))
        assertEquals(Tone.IDLE, s.tone(Group.KEEP))
        assertEquals(lineOf(R.string.keep_na_official), s.keepReason())
        // why is said once above the switches, not three times beside them
        assertNull(s.value(Keep.UI))
        assertFalse(s.anyPending)
        assertEquals(2, s.working)
        val old = status("keep_why" to "controller", "ui_state" to "na", "home_state" to "na")
        assertEquals(lineOf(R.string.not_supported), old.short(Group.KEEP))
        assertEquals(lineOf(R.string.keep_na_controller), old.keepReason())
    }

    @Test
    fun `why the GPU fix is not there`() {
        val never = status("gpu_state" to "na", "gpu_why" to "setting")
        assertEquals(lineOf(R.string.gpu_na_setting), never.note(Fix.GPU))
        // with nothing else on, the group says it of its first switch
        assertEquals(lineOf(R.string.not_needed), never.short(Group.ALLOC))
        assertEquals(Tone.IDLE, never.tone(Group.ALLOC))
        val other = status("gpu_state" to "na", "gpu_why" to "driver")
        assertEquals(lineOf(R.string.gpu_na_driver), other.note(Fix.GPU))
        assertEquals(lineOf(R.string.not_supported), other.short(Group.ALLOC))
        assertEquals(
            lineOf(R.string.gpu_na_series, "android15-6.6"),
            status("gpu_state" to "na", "gpu_why" to "kernel", "gpu_series" to "android15-6.6").note(Fix.GPU),
        )
        assertEquals(lineOf(R.string.gpu_na_kernel), status("gpu_state" to "na", "gpu_why" to "kernel").note(Fix.GPU))
        val refused = status("gpu_state" to "err", "gpu_why" to "insmod")
        assertEquals(lineOf(R.string.gpu_err), refused.note(Fix.GPU))
        assertEquals(lineOf(R.string.failed), refused.short(Group.ALLOC))
        assertEquals(Tone.BAD, refused.tone(Group.ALLOC))
        assertEquals(3, refused.working)
    }

    @Test
    fun `the hook into kvmalloc is the second switch of the allocation group`() {
        assertEquals(listOf(Fix.GPU, Fix.KVMALLOC), Group.ALLOC.fixes)
        val on = status("kvmalloc" to "1", "kvmalloc_state" to "on", "kvmalloc_seen" to "1300", "kvmalloc_changed" to "1234")
        assertNull(on.note(Fix.KVMALLOC))
        assertEquals(Tone.GOOD, on.tone(Fix.KVMALLOC))
        assertEquals(countOf(R.plurals.switches_on, 2), on.short(Group.ALLOC))
        assertEquals(5, on.working)
        val alone = status("gpu" to "0", "gpu_state" to "off", "kvmalloc" to "1", "kvmalloc_state" to "on")
        assertEquals(countOf(R.plurals.switches_on, 1), alone.short(Group.ALLOC))
        assertEquals(Tone.GOOD, alone.tone(Group.ALLOC))
        val wanted = status("kvmalloc" to "1")
        assertEquals(lineOf(R.string.not_applied), wanted.note(Fix.KVMALLOC))
        assertTrue(wanted.anyPending)
    }

    @Test
    fun `why the hook into kvmalloc is not there`() {
        val newer = status("kvmalloc_state" to "na", "kvmalloc_why" to "builtin")
        assertEquals(lineOf(R.string.kvmalloc_na_builtin), newer.note(Fix.KVMALLOC))
        val older = status("kvmalloc_state" to "na", "kvmalloc_why" to "kernel", "gpu_series" to "android15-6.6")
        assertEquals(lineOf(R.string.gpu_na_series, "android15-6.6"), older.note(Fix.KVMALLOC))
        val bare = status("kvmalloc_state" to "na", "kvmalloc_why" to "hook")
        assertEquals(lineOf(R.string.kernel_na), bare.note(Fix.KVMALLOC))
        // none of this is the group's business while its other switch works
        assertEquals(countOf(R.plurals.switches_on, 1), bare.short(Group.ALLOC))
        val refused = status("kvmalloc" to "1", "kvmalloc_state" to "err", "kvmalloc_why" to "insmod")
        assertEquals(lineOf(R.string.gpu_err), refused.note(Fix.KVMALLOC))
        assertEquals(lineOf(R.string.failed), refused.short(Group.ALLOC))
        assertEquals(Tone.BAD, refused.tone(Group.ALLOC))
        // the phone went down after the switch: it is off again and says why, the group carries on
        val tripped = status("kvmalloc" to "0", "kvmalloc_state" to "err", "kvmalloc_why" to "reboot")
        assertEquals(lineOf(R.string.kvmalloc_err_reboot), tripped.note(Fix.KVMALLOC))
        assertEquals(Tone.BAD, tripped.tone(Fix.KVMALLOC))
        assertEquals(countOf(R.plurals.switches_on, 1), tripped.short(Group.ALLOC))
        assertFalse(tripped.anyPending)
    }

    @Test
    fun `switched off is off, not pending`() {
        val s = status("gpu" to "0", "gpu_state" to "off", "gpu_was" to "")
        assertNull(s.note(Fix.GPU))
        assertEquals(lineOf(R.string.off), s.short(Group.ALLOC))
        assertEquals(Tone.IDLE, s.tone(Fix.GPU))
        assertFalse(s.anyPending)
        assertEquals(3, s.working)
        val threads = status("rt" to "0", "rt_state" to "off", "rt_found" to "0", "rt_now" to "0", "hint" to "0", "hint_state" to "off")
        assertEquals(lineOf(R.string.off), threads.short(Group.THREAD))
        assertEquals(Tone.IDLE, threads.tone(Group.THREAD))
        assertFalse(threads.anyPending)
        // nothing kept in RAM because every switch is off
        val none = status("ui" to "0", "ui_state" to "off", "home" to "0", "home_state" to "off")
        assertEquals(lineOf(R.string.off), none.short(Group.KEEP))
        assertEquals(Tone.IDLE, none.tone(Group.KEEP))
        assertEquals(2, none.working)
    }

    @Test
    fun `paused comes before everything else`() {
        val s = status("paused" to "1", *fresh)
        assertTrue(s.paused)
        assertFalse(s.anyPending)
    }

    @Test
    fun `an unknown theme falls back to dark`() {
        assertEquals(ThemeChoice.DARK, ThemeChoice.parse(null))
        assertEquals(ThemeChoice.DARK, ThemeChoice.parse("PURPLE"))
        assertEquals(ThemeChoice.LIGHT, ThemeChoice.parse("LIGHT"))
    }
}
