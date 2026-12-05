@file:OptIn(
    ExperimentalMaterial3Api::class,
    ExperimentalMaterial3ExpressiveApi::class,
    ExperimentalLayoutApi::class,
)

package dev.arcatva.dejank

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.ListItemShapes
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedToggleButton
import androidx.compose.material3.SegmentedListItem
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp

@Composable
fun Line.text(): String {
    val count = quantity ?: return stringResource(id, *args.toTypedArray())
    return LocalContext.current.resources.getQuantityString(id, count, *args.toTypedArray())
}

/** Under the app's name: how many switches are at work. With none, what the app is for. */
@Composable
fun headline(status: Status): String = when {
    status.paused -> stringResource(R.string.headline_paused)
    status.working == 0 -> stringResource(R.string.tagline)
    else -> LocalContext.current.resources.getQuantityString(R.plurals.fixes_working, status.working, status.working)
}

@Composable
fun LoadingScreen(padding: PaddingValues) {
    Box(
        Modifier
            .fillMaxSize()
            .padding(padding),
        contentAlignment = Alignment.Center,
    ) {
        LoadingIndicator()
    }
}

@Composable
fun MessageScreen(padding: PaddingValues, title: String, body: String, onRetry: () -> Unit) {
    Box(
        Modifier
            .fillMaxSize()
            .padding(padding),
        contentAlignment = Alignment.TopCenter,
    ) {
        Column(
            Modifier
                .widthIn(max = 640.dp)
                .fillMaxWidth()
                .padding(horizontal = 24.dp, vertical = 16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(title, style = MaterialTheme.typography.headlineSmall)
            Text(
                body,
                style = MaterialTheme.typography.bodyLarge,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Button(onClick = onRetry) { Text(stringResource(R.string.retry)) }
        }
    }
}

/** Something that restarts: the sentence that says what, and what to do on yes. */
private class Restart(val text: Int, val go: () -> Unit)

/**
 * The list of groups, or the switches of the one that is [open]. On a wide
 * screen both are there side by side.
 */
@Composable
fun ReadyScreen(
    status: Status,
    busy: Boolean,
    theme: ThemeChoice,
    wide: Boolean,
    open: Group?,
    onOpen: (Group) -> Unit,
    actions: Actions,
    appVersion: String,
    modifier: Modifier = Modifier,
) {
    // Keeping System UI or the home app restarts it, and Android itself is
    // started again for the real-time threads; that is asked first.
    var confirm by remember { mutableStateOf<Restart?>(null) }
    val ask: (Int, () -> Unit) -> Unit = { text, go -> confirm = Restart(text, go) }
    val gap = Arrangement.spacedBy(16.dp)

    Box(modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        if (status.api != EXPECTED_API) {
            Column(
                Modifier
                    .widthIn(max = 640.dp)
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp),
            ) {
                Banner(stringResource(R.string.update_title), stringResource(R.string.update_text))
            }
        } else if (wide) {
            val shown = open ?: Group.KEEP
            Row(
                Modifier
                    .widthIn(max = 1200.dp)
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp),
                horizontalArrangement = gap,
            ) {
                Column(
                    Modifier
                        .weight(1f)
                        .verticalScroll(rememberScrollState())
                        .padding(top = 4.dp, bottom = 32.dp),
                    verticalArrangement = gap,
                ) {
                    Home(status, busy, theme, shown, onOpen, ask, actions, appVersion)
                }
                Column(
                    Modifier
                        .weight(1f)
                        .verticalScroll(rememberScrollState())
                        .padding(top = 4.dp, bottom = 32.dp),
                    verticalArrangement = gap,
                ) {
                    Text(
                        stringResource(shown.title),
                        Modifier.padding(horizontal = 8.dp),
                        style = MaterialTheme.typography.titleLarge,
                    )
                    Detail(shown, status, busy, ask, actions, alone = false)
                }
            }
        } else {
            Column(
                Modifier
                    .widthIn(max = 640.dp)
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 32.dp),
                verticalArrangement = gap,
            ) {
                if (open == null) {
                    Home(status, busy, theme, null, onOpen, ask, actions, appVersion)
                } else {
                    Detail(open, status, busy, ask, actions, alone = true)
                }
            }
        }
    }

    confirm?.let { asked ->
        AlertDialog(
            onDismissRequest = { confirm = null },
            title = { Text(stringResource(R.string.restart_title)) },
            text = { Text(stringResource(asked.text)) },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirm = null
                        asked.go()
                    },
                ) { Text(stringResource(R.string.restart)) }
            },
            dismissButton = { TextButton(onClick = { confirm = null }) { Text(stringResource(R.string.cancel)) } },
        )
    }
}

// ------------------------------------------------------------------ first screen

/**
 * Android has to start again for the real-time threads: said on the first
 * screen, where it is seen after applying, and with the switch itself.
 */
@Composable
private fun RestartBanner(busy: Boolean, ask: (Int, () -> Unit) -> Unit, actions: Actions) {
    Banner(
        title = stringResource(R.string.soft_title),
        text = stringResource(R.string.soft_text),
        button = stringResource(R.string.restart),
        busy = busy,
        onClick = { ask(R.string.soft_text, actions.soft) },
    )
}

/** [selected] is the group whose switches are beside the list on a wide screen; null where the list is alone. */
@Composable
private fun ColumnScope.Home(
    status: Status,
    busy: Boolean,
    theme: ThemeChoice,
    selected: Group?,
    onOpen: (Group) -> Unit,
    ask: (Int, () -> Unit) -> Unit,
    actions: Actions,
    appVersion: String,
) {
    if (status.paused) {
        Banner(
            title = stringResource(R.string.paused_title),
            text = stringResource(R.string.paused_text),
            button = stringResource(R.string.resume),
            busy = busy,
            onClick = actions.resume,
        )
    } else if (status.anyPending) {
        Banner(
            title = stringResource(R.string.pending_title),
            button = stringResource(R.string.apply),
            busy = busy,
            onClick = { if (status.applyRestarts) ask(R.string.restart_text, actions.apply) else actions.apply() },
        )
    } else if (status.needsRestart) {
        RestartBanner(busy, ask, actions)
    }

    Column(verticalArrangement = Arrangement.spacedBy(ListItemDefaults.SegmentedGap)) {
        Group.entries.forEachIndexed { i, group ->
            GroupRow(
                group = group,
                status = status,
                selected = selected?.let { it == group },
                onClick = { onOpen(group) },
                shapes = ListItemDefaults.segmentedShapes(index = i, count = Group.entries.size),
            )
        }
    }

    FlowRow(
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        ThemeChoice.entries.forEach { choice ->
            OutlinedToggleButton(
                checked = theme == choice,
                onCheckedChange = { if (it) actions.setTheme(choice) },
            ) { Text(stringResource(choice.label)) }
        }
    }
    Row(verticalAlignment = Alignment.CenterVertically) {
        TextButton(onClick = actions.copyReport) { Text(stringResource(R.string.copy_report)) }
        TextButton(onClick = actions.openSource) { Text(stringResource(R.string.source)) }
        Spacer(Modifier.weight(1f))
        Text(
            status.version.ifEmpty { appVersion },
            Modifier.padding(end = 12.dp),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.outline,
        )
    }
}

/**
 * One group: its name, what it is for, and in a word or a number how it
 * stands. Tapping opens its switches. [selected] is null where no group is
 * shown beside the list.
 */
@Composable
internal fun GroupRow(
    group: Group,
    status: Status,
    selected: Boolean?,
    onClick: () -> Unit,
    shapes: ListItemShapes,
) {
    val scheme = MaterialTheme.colorScheme
    val on = status.count(group) > 0
    val colors = ListItemDefaults.colors(containerColor = scheme.surfaceContainer)
    val leading: @Composable () -> Unit = {
        Surface(
            shape = MaterialTheme.shapes.medium,
            color = if (on) scheme.primaryContainer else scheme.surfaceContainerHighest,
            contentColor = if (on) scheme.onPrimaryContainer else scheme.onSurfaceVariant,
        ) {
            Icon(
                painterResource(group.icon),
                contentDescription = null,
                modifier = Modifier
                    .padding(10.dp)
                    .size(24.dp),
            )
        }
    }
    val trailing: @Composable () -> Unit = {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                status.short(group).text(),
                style = MaterialTheme.typography.labelLarge,
                color = status.tone(group).color(),
                maxLines = 1,
                softWrap = false,
            )
            Spacer(Modifier.width(4.dp))
            Icon(
                painterResource(R.drawable.ic_chevron),
                contentDescription = null,
                modifier = Modifier.size(20.dp),
                tint = scheme.outline,
            )
        }
    }
    val supporting: @Composable () -> Unit = { Text(stringResource(group.promise)) }
    val name: @Composable () -> Unit = { Text(stringResource(group.title)) }
    if (selected == null) {
        SegmentedListItem(
            onClick = onClick,
            shapes = shapes,
            colors = colors,
            leadingContent = leading,
            trailingContent = trailing,
            supportingContent = supporting,
            content = name,
        )
    } else {
        SegmentedListItem(
            selected = selected,
            onClick = onClick,
            shapes = shapes,
            colors = colors,
            leadingContent = leading,
            trailingContent = trailing,
            supportingContent = supporting,
            content = name,
        )
    }
}

// ------------------------------------------------------------------ one group

/** [alone]: the first screen is not beside this one, so what it would say is said here. */
@Composable
private fun ColumnScope.Detail(
    group: Group,
    status: Status,
    busy: Boolean,
    ask: (Int, () -> Unit) -> Unit,
    actions: Actions,
    alone: Boolean,
) {
    when (group) {
        Group.THREAD -> ThreadDetail(status, busy, ask, actions, alone)
        Group.KEEP -> KeepDetail(status, busy, ask, actions)
        Group.ALLOC -> AllocDetail(status, busy, actions)
    }
}

/** One sentence, the switch, and the way to start Android again while it waits for that. */
@Composable
private fun ColumnScope.ThreadDetail(
    status: Status,
    busy: Boolean,
    ask: (Int, () -> Unit) -> Unit,
    actions: Actions,
    alone: Boolean,
) {
    Hint(stringResource(Group.THREAD.about), Modifier.padding(horizontal = 8.dp))
    FixRows(Group.THREAD.fixes, status, busy, actions)
    if (alone && status.needsRestart) RestartBanner(busy, ask, actions)
    Hint(stringResource(R.string.fifo_note), Modifier.padding(horizontal = 8.dp))
}

/** One sentence and a switch for each fix. */
@Composable
private fun ColumnScope.AllocDetail(status: Status, busy: Boolean, actions: Actions) {
    Hint(stringResource(Group.ALLOC.about), Modifier.padding(horizontal = 8.dp))
    FixRows(Group.ALLOC.fixes, status, busy, actions)
}

/** A switch per fix. Under its name: what it does, or what is wrong with it. */
@Composable
private fun FixRows(fixes: List<Fix>, status: Status, busy: Boolean, actions: Actions) {
    Column(verticalArrangement = Arrangement.spacedBy(ListItemDefaults.SegmentedGap)) {
        fixes.forEachIndexed { i, fix ->
            val usable = status.state(fix) != FixState.NA
            val note = status.note(fix)
            SwitchRow(
                title = stringResource(fix.title),
                summary = note?.text() ?: stringResource(fix.role),
                summaryColor = if (note != null) status.tone(fix).color() else MaterialTheme.colorScheme.onSurfaceVariant,
                checked = usable && status.wanted(fix),
                enabled = usable && !busy,
                onToggle = { actions.set(fix.key, it) },
                shapes = ListItemDefaults.segmentedShapes(index = i, count = fixes.size),
            )
        }
    }
}

/** How much is kept, one sentence, and a switch per process. */
@Composable
private fun ColumnScope.KeepDetail(status: Status, busy: Boolean, ask: (Int, () -> Unit) -> Unit, actions: Actions) {
    if (status.keepWhy.isNotEmpty()) {
        Hint(status.keepReason().text(), Modifier.padding(horizontal = 8.dp))
    } else {
        val count = status.count(Group.KEEP)
        if (count > 0) {
            Surface(
                modifier = Modifier.fillMaxWidth(),
                shape = MaterialTheme.shapes.extraLarge,
                color = MaterialTheme.colorScheme.surfaceContainer,
            ) {
                Row(Modifier.padding(20.dp)) {
                    Text(
                        size(status.keptKb),
                        Modifier.alignByBaseline(),
                        style = MaterialTheme.typography.headlineSmall,
                    )
                    Spacer(Modifier.width(8.dp))
                    Hint(countOf(R.plurals.kept_items, count).text(), Modifier.alignByBaseline())
                }
            }
        }
        Hint(stringResource(Group.KEEP.about), Modifier.padding(horizontal = 8.dp))
    }
    KeepGroup(stringResource(R.string.keep_apps), Keep.entries.filter { it.restarts }, status, busy, ask, actions)
    KeepGroup(stringResource(R.string.keep_system), Keep.entries.filter { !it.restarts }, status, busy, ask, actions)
    Section(stringResource(R.string.keep_gpu)) {
        val fix = Fix.SHADERC
        val usable = status.state(fix) != FixState.NA
        SwitchRow(
            title = stringResource(fix.title),
            summary = stringResource(fix.role),
            value = status.shadercValue()?.text(),
            valueColor = status.tone(fix).color(),
            checked = usable && status.wanted(fix),
            enabled = usable && !busy,
            onToggle = { actions.set(fix.key, it) },
            shapes = ListItemDefaults.segmentedShapes(index = 0, count = 1),
        )
    }
}

/** A named stack of switches. */
@Composable
private fun Section(title: String, rows: @Composable ColumnScope.() -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(
            title,
            Modifier.padding(horizontal = 8.dp),
            style = MaterialTheme.typography.titleSmall,
            color = MaterialTheme.colorScheme.primary,
        )
        Column(verticalArrangement = Arrangement.spacedBy(ListItemDefaults.SegmentedGap), content = rows)
    }
}

@Composable
private fun KeepGroup(
    title: String,
    keeps: List<Keep>,
    status: Status,
    busy: Boolean,
    ask: (Int, () -> Unit) -> Unit,
    actions: Actions,
) {
    Section(title) {
        keeps.forEachIndexed { i, keep ->
            val kept = status.kept(keep)
            val usable = kept.state != KeepState.NA && kept.state != KeepState.NONE
            SwitchRow(
                title = stringResource(keep.title),
                summary = stringResource(keep.role),
                value = status.value(keep)?.text(),
                valueLabel = status.rule(keep)?.text(),
                valueColor = status.tone(keep).color(),
                checked = usable && kept.wanted,
                enabled = usable && !busy,
                onToggle = { on ->
                    if (on && keep.restarts) {
                        ask(R.string.restart_text) { actions.set(keep.key, true) }
                    } else {
                        actions.set(keep.key, on)
                    }
                },
                shapes = ListItemDefaults.segmentedShapes(index = i, count = keeps.size),
            )
        }
    }
}

/**
 * One switch: its name, one line under it, and at most a number or a word
 * beside it. [valueLabel] says in a word what the number is and stands over
 * it, so that the two together are no wider than the number.
 */
@Composable
internal fun SwitchRow(
    title: String,
    summary: String?,
    checked: Boolean,
    enabled: Boolean,
    onToggle: (Boolean) -> Unit,
    shapes: ListItemShapes,
    summaryColor: Color = MaterialTheme.colorScheme.onSurfaceVariant,
    value: String? = null,
    valueLabel: String? = null,
    valueColor: Color = MaterialTheme.colorScheme.onSurfaceVariant,
) {
    val supporting: (@Composable () -> Unit)? =
        if (summary != null) {
            { Text(summary, color = summaryColor) }
        } else {
            null
        }
    SegmentedListItem(
        shapes = shapes,
        colors = ListItemDefaults.colors(containerColor = MaterialTheme.colorScheme.surfaceContainer),
        supportingContent = supporting,
        trailingContent = {
            Row(verticalAlignment = Alignment.CenterVertically) {
                // tight on purpose: on a narrow cover screen with large text the name needs the room
                if (value != null) {
                    Column(horizontalAlignment = Alignment.End) {
                        if (valueLabel != null) {
                            Text(
                                valueLabel,
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                maxLines = 1,
                                softWrap = false,
                            )
                        }
                        Text(value, style = MaterialTheme.typography.labelLarge, color = valueColor, maxLines = 1, softWrap = false)
                    }
                    Spacer(Modifier.width(8.dp))
                }
                Switch(checked = checked, onCheckedChange = onToggle, enabled = enabled)
            }
        },
        content = { Text(title) },
    )
}

// ------------------------------------------------------------ building blocks

/** Waiting and failed stand out; everything else is said quietly. */
@Composable
private fun Tone.color(): Color = when (this) {
    Tone.WAITING -> MaterialTheme.colorScheme.tertiary
    Tone.BAD -> MaterialTheme.colorScheme.error
    Tone.GOOD, Tone.IDLE -> MaterialTheme.colorScheme.onSurfaceVariant
}

/** Something to do before the fixes work: apply after an install, resume after a failed start, a restart. */
@Composable
internal fun Banner(
    title: String,
    text: String? = null,
    button: String? = null,
    busy: Boolean = false,
    onClick: () -> Unit = {},
) {
    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = MaterialTheme.shapes.extraLarge,
        color = MaterialTheme.colorScheme.tertiaryContainer,
        contentColor = MaterialTheme.colorScheme.onTertiaryContainer,
    ) {
        Row(
            Modifier.padding(start = 20.dp, top = 14.dp, end = 14.dp, bottom = 14.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(title, style = MaterialTheme.typography.titleMedium)
                if (text != null) Text(text, style = MaterialTheme.typography.bodyMedium)
            }
            if (button != null) {
                Spacer(Modifier.width(12.dp))
                Button(onClick = onClick, enabled = !busy) { Text(button) }
            }
        }
    }
}

@Composable
internal fun Hint(text: String, modifier: Modifier = Modifier, color: Color = MaterialTheme.colorScheme.onSurfaceVariant) {
    Text(text, modifier, style = MaterialTheme.typography.bodyMedium, color = color)
}
