package com.cabalmail.android.ui.mail

import android.content.ActivityNotFoundException
import android.content.Intent
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Email
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.AssistChip
import androidx.compose.material3.BottomAppBar
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.FileProvider
import com.cabalmail.android.R
import com.cabalmail.android.Shortcut
import com.cabalmail.android.ui.settings.flagColor
import com.cabalmail.android.ui.theme.ColorTokens
import com.cabalmail.android.ui.theme.FlagDot
import com.cabalmail.android.ui.theme.FlagDotMark
import com.cabalmail.android.ui.theme.FlagMenu
import com.cabalmail.android.ui.theme.FlagMenuRow
import com.cabalmail.android.ui.theme.FlagToggle
import com.cabalmail.android.ui.theme.UiLabel
import com.cabalmail.android.ui.theme.starTogglePainter
import com.cabalmail.android.ui.theme.text
import com.cabalmail.kit.compose.ReplyBuilder
import com.cabalmail.kit.models.Attachment
import com.cabalmail.kit.models.AuthResults
import com.cabalmail.kit.models.Envelope
import com.cabalmail.kit.models.InboundTlsWarning
import com.cabalmail.kit.models.mailboxDisplayName
import com.cabalmail.kit.models.readerModeHtml
import com.cabalmail.kit.models.sentInstant
import com.cabalmail.kit.models.upgradeInsecureRequests
import com.cabalmail.kit.settings.DisposeAction
import com.cabalmail.kit.settings.DisposeAdvance
import com.cabalmail.kit.settings.FlagPaletteEntry
import kotlinx.coroutines.launch
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MessageDetailScreen(
    state: MessageDetailUiState,
    viewModel: MessageDetailViewModel,
    bimiLookup: suspend (String) -> String?,
    onBack: () -> Unit,
    /** Open compose on the staged draft; `replaceMessage` pops this reader first (Edit Draft). */
    onCompose: (draftId: String, replaceMessage: Boolean) -> Unit,
    modifier: Modifier = Modifier,
    /** False inside a side-by-side pane, where the list already has one. */
    showBack: Boolean = true,
    /** Keyboard chords (plan §7.2): reply, reply-all, toggle read / flag. */
    handleShortcuts: Boolean = true,
    /**
     * Resolves the after-dispose target from the surrounding list, evaluated
     * at action time (before the disposal prunes the window). Null when the
     * reader has no list context (e.g. opened from search) — disposes then
     * fall back to [onBack].
     */
    computeAdvance: ((disposedUid: Long, advance: DisposeAdvance) -> Long?)? = null,
    /** Opens the advance target in this reader's place. */
    onOpenMessage: ((Long) -> Unit)? = null,
) {
    val preferencesRepository = viewModel.container.preferences
    val preferences by preferencesRepository.preferences.collectAsState()
    val scope = rememberCoroutineScope()

    /** The advance target, resolved when a dispose starts (pre-prune). */
    val pendingAdvanceUid = remember { mutableStateOf<Long?>(null) }

    /** A purge awaiting confirmation, carrying its menu pick (null = primary tap). */
    var pendingPurge by remember { mutableStateOf<Pair<DisposeAction?, DisposeAdvance>?>(null) }

    /**
     * Runs a dispose: a menu pick ([action] non-null) becomes the new
     * preference pair first, mirroring the Apple split menu; purges detour
     * through the confirmation dialog.
     */
    val beginDispose: (DisposeAction?, DisposeAdvance) -> Unit = { action, advance ->
        if (action != null) {
            scope.launch {
                preferencesRepository.update {
                    it.copy(disposeAction = action, disposeAdvance = advance)
                }
            }
        }
        val intent =
            action?.let { DisposeIntent.explicit(it, viewModel.folderName) }
                ?: DisposeIntent.standard(preferences.disposeAction, viewModel.folderName)
        if (intent == DisposeIntent.Purge) {
            pendingPurge = action to advance
        } else {
            pendingAdvanceUid.value =
                state.envelope?.id?.let { uid -> computeAdvance?.invoke(uid, advance) }
            viewModel.dispose(action)
        }
    }

    LaunchedEffect(handleShortcuts) {
        if (!handleShortcuts) {
            return@LaunchedEffect
        }
        viewModel.container.shortcuts.events.collect { shortcut ->
            // Live state, not the parameter captured when the effect began.
            val envelope = viewModel.state.value.envelope ?: return@collect
            when (shortcut) {
                Shortcut.REPLY -> viewModel.startReply(ReplyBuilder.Mode.REPLY)
                Shortcut.REPLY_ALL -> viewModel.startReply(ReplyBuilder.Mode.REPLY_ALL)
                Shortcut.TOGGLE_READ -> viewModel.setFlag("\\Seen", !envelope.isSeen)
                // The default flag, read live for the same reason.
                Shortcut.TOGGLE_FLAG ->
                    FlagToggle
                        .defaultFlag(
                            viewModel.container.preferences.preferences.value.flagPalette,
                        ).let { flag -> viewModel.setFlag(flag.slot, !flag.isSetIn(envelope.flags)) }
                Shortcut.COMPOSE -> Unit
            }
        }
    }
    LaunchedEffect(state.departed) {
        if (state.departed) {
            val target = pendingAdvanceUid.value
            if (target != null && onOpenMessage != null) {
                onOpenMessage(target)
            } else {
                onBack()
            }
        }
    }
    LaunchedEffect(state.composeDraftId) {
        val draftId = state.composeDraftId ?: return@LaunchedEffect
        val replace = state.composeReplacesMessage
        viewModel.consumeCompose()
        onCompose(draftId, replace)
    }

    val context = LocalContext.current
    LaunchedEffect(state.openFile) {
        val (file, mime) = state.openFile ?: return@LaunchedEffect
        viewModel.consumeOpenFile()
        val uri =
            FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
        val intent =
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, mime)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        try {
            context.startActivity(intent)
        } catch (_: ActivityNotFoundException) {
            viewModel.reportOpenFailure()
        }
    }

    var showMoveSheet by remember { mutableStateOf(false) }
    var menuOpen by remember { mutableStateOf(false) }
    var linkTarget by remember { mutableStateOf<LinkMenuTarget?>(null) }

    Scaffold(
        modifier = modifier.fillMaxSize(),
        topBar = {
            TopAppBar(
                title = {},
                navigationIcon = {
                    if (showBack) {
                        IconButton(onClick = onBack) {
                            Icon(
                                Icons.AutoMirrored.Filled.ArrowBack,
                                contentDescription = stringResource(R.string.back),
                            )
                        }
                    }
                },
                actions = {
                    IconButton(
                        onClick = { viewModel.setFlag("\\Seen", state.envelope?.isSeen != true) },
                        enabled = !state.busy,
                    ) {
                        Icon(
                            Icons.Default.Email,
                            contentDescription = stringResource(readerReadToggleLabel(state.envelope?.isSeen == true)),
                        )
                    }
                    // The star button sets and clears the default flag, the
                    // first entry of Settings > Flags, under its name and in
                    // its color.
                    val defaultFlag = FlagToggle.defaultFlag(preferences.flagPalette)
                    val flagIsSet = defaultFlag.isSetIn(state.envelope?.flags.orEmpty())
                    ReaderFlagButton(
                        flag = defaultFlag,
                        isSet = flagIsSet,
                        onToggle = { viewModel.setFlag(defaultFlag.slot, !flagIsSet) },
                        enabled = !state.busy,
                    )
                    DisposeSplitButton(
                        folder = viewModel.folderName,
                        preferredAction = preferences.disposeAction,
                        preferredAdvance = preferences.disposeAdvance,
                        enabled = !state.busy,
                        onDispose = beginDispose,
                    )
                    IconButton(onClick = { menuOpen = true }) {
                        Icon(Icons.Default.MoreVert, contentDescription = stringResource(R.string.more_actions))
                    }
                    DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                        // Flags: one check-marked item per flag in the order
                        // of Settings > Flags, the built-in one included,
                        // plus any flag the message carries whose entry was
                        // deleted (FlagMenu.rows). Not shown when the
                        // default flag is all there is: the star button
                        // beside the menu already toggles it.
                        FlagMenu
                            .rows(preferences.flagPalette, state.envelope?.flags.orEmpty())
                            .takeUnless { FlagMenu.isOnlyTheDefault(it, preferences.flagPalette) }
                            .orEmpty()
                            .forEach { row ->
                                FlagMenuItem(row) {
                                    menuOpen = false
                                    viewModel.setFlag(row.slot, !row.isOn)
                                }
                            }
                        DropdownMenuItem(
                            text = { Text(stringResource(R.string.move_to)) },
                            onClick = {
                                menuOpen = false
                                viewModel.loadFolderChoices()
                                showMoveSheet = true
                            },
                        )
                        if (state.content?.bodyHtml?.isNotBlank() == true) {
                            DropdownMenuItem(
                                text = {
                                    Text(
                                        stringResource(
                                            when (state.renderMode) {
                                                RenderMode.ORIGINAL -> R.string.render_reader
                                                RenderMode.READER -> R.string.render_original
                                            },
                                        ),
                                    )
                                },
                                onClick = {
                                    menuOpen = false
                                    viewModel.toggleRenderMode()
                                },
                            )
                        }
                    }
                },
            )
        },
        bottomBar = {
            ComposeActionsBar(
                isDraftsFolder = viewModel.isDraftsFolder,
                enabled = state.envelope != null && !state.busy && !state.seedingCompose,
                onReply = { viewModel.startReply(ReplyBuilder.Mode.REPLY) },
                onReplyAll = { viewModel.startReply(ReplyBuilder.Mode.REPLY_ALL) },
                onForward = { viewModel.startReply(ReplyBuilder.Mode.FORWARD) },
                onEditDraft = viewModel::editDraft,
            )
        },
    ) { innerPadding ->
        Column(modifier = Modifier.padding(innerPadding).fillMaxSize()) {
            state.envelope?.let { envelope ->
                MessageHeader(envelope = envelope, bimiLookup = bimiLookup, palette = preferences.flagPalette)
                HorizontalDivider(modifier = Modifier.padding(vertical = 8.dp))
            }

            state.error?.let { message ->
                Column(
                    modifier = Modifier.padding(16.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Text(
                        text = message,
                        color = MaterialTheme.colorScheme.error,
                        style = MaterialTheme.typography.bodyMedium,
                    )
                    // `error` is shared with post-load failures (attachments, flags);
                    // only a body that never arrived gets the retry affordance.
                    if (state.content == null) {
                        OutlinedButton(
                            onClick = viewModel::retryLoad,
                            enabled = !state.busy,
                        ) {
                            Icon(Icons.Filled.Refresh, contentDescription = null)
                            Spacer(modifier = Modifier.width(8.dp))
                            Text(stringResource(R.string.retry))
                        }
                    }
                }
            }
            if (state.busy && state.content == null) {
                CircularProgressIndicator(modifier = Modifier.padding(16.dp))
            }

            if (state.attachments.isNotEmpty()) {
                AttachmentRow(
                    attachments = state.attachments,
                    downloading = state.downloading,
                    onOpen = viewModel::downloadAndOpen,
                )
            }

            val content = state.content
            if (content != null) {
                if (content.bodyHtml.isNotBlank()) {
                    if (!state.loadRemoteContent) {
                        TextButton(
                            onClick = viewModel::allowRemoteContent,
                            modifier = Modifier.padding(horizontal = 8.dp),
                        ) {
                            Text(stringResource(R.string.load_remote_content))
                        }
                    }
                    val html = state.resolvedHtml ?: content.bodyHtml
                    val darkMode = isSystemInDarkTheme()
                    HtmlBody(
                        html =
                            upgradeInsecureRequests(
                                when (state.renderMode) {
                                    RenderMode.ORIGINAL -> html
                                    RenderMode.READER -> readerModeHtml(html, darkMode)
                                },
                            ),
                        allowRemoteContent = state.loadRemoteContent,
                        onLinkTap = { url -> LinkMenuTarget.from(url)?.let { linkTarget = it } },
                        modifier = Modifier.fillMaxSize(),
                        // Reading position: restored from and streamed back
                        // to the per-install cache so a half-read message
                        // reopens where it was (resume-session plan, Phase B).
                        restoreFraction = state.restoreFraction,
                        onScrollFraction = viewModel::recordScroll,
                    )
                } else {
                    PlainTextBody(
                        text = content.bodyPlain,
                        onLinkTap = { url -> LinkMenuTarget.from(url)?.let { linkTarget = it } },
                        modifier =
                            Modifier
                                .fillMaxSize()
                                .verticalScroll(rememberScrollState())
                                .padding(16.dp),
                    )
                }
            }
        }
    }

    pendingPurge?.let { (action, advance) ->
        PurgeConfirmDialog(
            count = 1,
            onConfirm = {
                pendingPurge = null
                pendingAdvanceUid.value =
                    state.envelope?.id?.let { uid -> computeAdvance?.invoke(uid, advance) }
                viewModel.dispose(action)
            },
            onDismiss = { pendingPurge = null },
        )
    }

    linkTarget?.let { target ->
        LinkMenuSheet(target = target, onDismiss = { linkTarget = null })
    }

    if (showMoveSheet) {
        MoveSheet(
            choices = state.folderChoices,
            onPick = { destination ->
                showMoveSheet = false
                viewModel.move(destination)
            },
            onDismiss = { showMoveSheet = false },
        )
    }
}

// -------------------------------------------------------------- compose bar

/**
 * Reply / reply-all / forward (plan §5.2), or Edit Draft in the Drafts
 * folder (plan §5.3). A bottom bar so the top bar's existing controls keep
 * their footprint.
 */
@Composable
private fun ComposeActionsBar(
    isDraftsFolder: Boolean,
    enabled: Boolean,
    onReply: () -> Unit,
    onReplyAll: () -> Unit,
    onForward: () -> Unit,
    onEditDraft: () -> Unit,
) {
    BottomAppBar {
        if (isDraftsFolder) {
            TextButton(onClick = onEditDraft, enabled = enabled, modifier = Modifier.padding(horizontal = 8.dp)) {
                Icon(painterResource(R.drawable.ic_edit_note), contentDescription = null)
                Spacer(Modifier.width(8.dp))
                Text(stringResource(R.string.edit_draft))
            }
        } else {
            IconButton(onClick = onReply, enabled = enabled) {
                Icon(painterResource(R.drawable.ic_reply), contentDescription = stringResource(R.string.reply))
            }
            IconButton(onClick = onReplyAll, enabled = enabled) {
                Icon(painterResource(R.drawable.ic_reply_all), contentDescription = stringResource(R.string.reply_all))
            }
            IconButton(onClick = onForward, enabled = enabled) {
                Icon(painterResource(R.drawable.ic_forward), contentDescription = stringResource(R.string.forward))
            }
        }
    }
}

// ------------------------------------------------------------------- header

@Composable
private fun MessageHeader(
    envelope: Envelope,
    bimiLookup: suspend (String) -> String?,
    palette: List<FlagPaletteEntry> = emptyList(),
) {
    Column(modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp)) {
        Row {
            SenderAvatar(mailbox = envelope.from.firstOrNull(), bimiLookup = bimiLookup)
            Spacer(Modifier.width(12.dp))
            Column {
                Text(
                    text = envelope.subject.ifEmpty { stringResource(R.string.no_subject) },
                    style = MaterialTheme.typography.titleMedium,
                )
                Text(
                    text = envelope.from.joinToString { mailboxDisplayName(it) },
                    style = MaterialTheme.typography.bodySmall,
                )
                Text(
                    text =
                        envelope.sentInstant()?.let {
                            DateTimeFormatter
                                .ofLocalizedDateTime(FormatStyle.MEDIUM)
                                .withZone(ZoneId.systemDefault())
                                .format(it)
                        } ?: "",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.outline,
                )
            }
        }
        if (envelope.to.isNotEmpty()) {
            Text(
                text = stringResource(R.string.header_to, envelope.to.joinToString { mailboxDisplayName(it) }),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(top = 4.dp),
            )
        }
        if (envelope.cc.isNotEmpty()) {
            Text(
                text = stringResource(R.string.header_cc, envelope.cc.joinToString { mailboxDisplayName(it) }),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        HeaderChips(envelope = envelope)
        FlagChips(flags = envelope.flags, palette = palette)
    }
}

/**
 * Flag chips: color dot + label per flag the item carries, the built-in
 * flag included, in the order of Settings > Flags. A deleted slot's
 * surviving tag shows its slot id in gray, per the palette editor's
 * delete-confirmation copy. One view for both readers: [flags] is a
 * message's flag list, or a feed item's (`RssItem.paletteFlags`).
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun FlagChips(
    flags: List<String>,
    palette: List<FlagPaletteEntry>,
    modifier: Modifier = Modifier,
) {
    val marks = FlagDotMark.marks(flags, palette, limit = Int.MAX_VALUE)
    if (marks.isEmpty()) {
        return
    }
    // An item can carry every flag in the palette, so the chips wrap
    // rather than run off the header's edge.
    FlowRow(
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
        modifier = modifier.padding(top = 6.dp),
    ) {
        marks.forEach { mark ->
            Surface(shape = MaterialTheme.shapes.small, color = MaterialTheme.colorScheme.surfaceVariant) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp),
                ) {
                    // The chip's text names the flag; the dot is decoration.
                    FlagDot(mark, modifier = Modifier.clearAndSetSemantics {})
                    Spacer(Modifier.width(4.dp))
                    Text(text = mark.label, style = MaterialTheme.typography.labelSmall)
                }
            }
        }
    }
}

/**
 * One row of a flag menu (the reader's, and the list row's): a check mark
 * when the message carries the flag, else a dot in the flag's color, then
 * the flag's name. A tap toggles it.
 */
@Composable
internal fun FlagMenuItem(
    row: FlagMenuRow,
    onClick: () -> Unit,
) {
    DropdownMenuItem(
        text = { Text(row.label) },
        leadingIcon = {
            if (row.isOn) {
                Icon(Icons.Default.Check, contentDescription = null)
            } else {
                Box(
                    modifier =
                        Modifier
                            .size(10.dp)
                            .clip(CircleShape)
                            .background(flagColor(row.color)),
                )
            }
        },
        onClick = onClick,
    )
}

/**
 * What the reader's flag toggle says and draws for the message's state
 * (#1607). It was labelled "Flagged" and drew the same solid star either
 * way, so TalkBack announced "Flagged" on an unflagged message and sighted
 * users had only a 1.47:1 tint difference to go on. The label names what a
 * tap does, in the default flag's words ([FlagToggle.title]: "Flag" /
 * "Remove flag" for the built-in flag under its own name, "Urgent" /
 * "Remove Urgent" for any other), and the unset state draws a hollow star.
 * The filled star takes the flag's palette color. Pure, so it unit-tests
 * without Compose.
 */
internal data class ReaderFlagToggle(
    val label: UiLabel,
    val filledStar: Boolean,
    /** The palette color name the filled star is drawn in. */
    val color: String,
)

/** [flag] is the default flag, and [isSet] whether the open message or feed item carries it. */
internal fun readerFlagToggle(
    flag: FlagToggle,
    isSet: Boolean,
): ReaderFlagToggle = ReaderFlagToggle(label = flag.title(isSet), filledStar = isSet, color = flag.color)

/**
 * The reader's star button, the mail reader's and the feed reader's: it
 * sets and clears the default flag, and says and draws what
 * [readerFlagToggle] answers for the open item. The glyph comes from
 * [starTogglePainter], so the state reads by shape; the filled star takes
 * the flag's color and the hollow one [unsetTint].
 */
@Composable
internal fun ReaderFlagButton(
    flag: FlagToggle,
    isSet: Boolean,
    onToggle: () -> Unit,
    enabled: Boolean = true,
    unsetTint: Color = MaterialTheme.colorScheme.onSurfaceVariant,
) {
    val toggle = readerFlagToggle(flag, isSet)
    IconButton(onClick = onToggle, enabled = enabled) {
        Icon(
            starTogglePainter(toggle.filledStar),
            contentDescription = toggle.label.text(),
            tint = if (toggle.filledStar) flagColor(toggle.color) else unsetTint,
        )
    }
}

/**
 * What the reader's read toggle says for the message's state (#2171). Its
 * label was the constant "Toggle read" in both states, so TalkBack never
 * named what a tap would do, while the flag toggle beside it and the feed
 * reader's matching button both do. The strings are the mail surface's own
 * `mark_read` / `mark_unread` -- what the message list's menu, its row
 * actions and its swipes already say -- rather than the feed reader's
 * `feed_mark_as_*` wording. Pure, so it unit-tests without Compose.
 */
@StringRes
internal fun readerReadToggleLabel(isSeen: Boolean): Int = if (isSeen) R.string.mark_unread else R.string.mark_read

/** How a header chip is tinted: a pass, an advisory failure, or a danger. */
internal enum class HeaderChipTone { Ok, Warning, Danger }

private data class HeaderChip(
    val label: String,
    val tone: HeaderChipTone,
    /** What TalkBack reads instead of [label], when the label alone is too terse. */
    val description: String? = null,
)

/**
 * SPF/DKIM/DMARC verdicts, the priority marker (plan §4.3), and the
 * transport-encryption warning: a danger "TLS none" chip when the message
 * reached Cabalmail unencrypted, a warning "TLS 1.2" (or similar) chip when
 * it arrived over TLS older than 1.3 or with a short key, and the same chips
 * when a server earlier on its route admitted to either. No chip for a clean
 * session: the last hop is one of several, an earlier hop's claim of good
 * encryption proves nothing, and opportunistic TLS proves little
 * (docs/inbound-tls.md).
 */
@Composable
private fun HeaderChips(envelope: Envelope) {
    val results: AuthResults? = envelope.authResults
    val tlsWarning = envelope.inboundTls?.warning
    val chips =
        buildList {
            if (envelope.isHighPriority) {
                add(HeaderChip(stringResource(R.string.priority_high), HeaderChipTone.Ok))
            }
            results?.spf?.let { add(HeaderChip("SPF $it", authChipTone(it))) }
            results?.dkim?.let { add(HeaderChip("DKIM $it", authChipTone(it))) }
            results?.dmarc?.let { add(HeaderChip("DMARC $it", authChipTone(it))) }
            if (tlsWarning != null) {
                add(
                    HeaderChip(
                        label = "TLS ${tlsWarning.chipToken}",
                        tone = inboundTlsChipTone(tlsWarning),
                        description = inboundTlsDescription(tlsWarning),
                    ),
                )
            }
        }
    if (chips.isEmpty()) {
        return
    }
    Row(
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        modifier = Modifier.padding(top = 6.dp),
    ) {
        chips.forEach { chip ->
            // A pass is the success wash; a failure the warning wash, since
            // it is advisory about the message rather than an app error; an
            // unencrypted arrival the danger wash.
            val (wash, foreground) =
                when (chip.tone) {
                    HeaderChipTone.Ok -> ColorTokens.successWash() to ColorTokens.successFg()
                    HeaderChipTone.Warning -> ColorTokens.warningWash() to ColorTokens.warningFg()
                    HeaderChipTone.Danger -> ColorTokens.dangerWash() to ColorTokens.dangerFg()
                }
            Surface(
                shape = MaterialTheme.shapes.small,
                color = wash,
                contentColor = foreground,
                modifier =
                    chip.description?.let { description ->
                        Modifier.clearAndSetSemantics { contentDescription = description }
                    } ?: Modifier,
            ) {
                Text(
                    text = chip.label,
                    style = MaterialTheme.typography.labelSmall,
                    modifier = Modifier.padding(horizontal = 6.dp, vertical = 2.dp),
                )
            }
        }
    }
}

/** A verdict chip's tone: only `pass` is a pass; everything else advises. */
internal fun authChipTone(verdict: String): HeaderChipTone =
    if (verdict ==
        "pass"
    ) {
        HeaderChipTone.Ok
    } else {
        HeaderChipTone.Warning
    }

/** Red for an unencrypted hop, amber for a weak one. Pure, so it unit-tests without Compose. */
internal fun inboundTlsChipTone(warning: InboundTlsWarning): HeaderChipTone =
    when (warning) {
        is InboundTlsWarning.Plaintext -> HeaderChipTone.Danger
        is InboundTlsWarning.Weak -> HeaderChipTone.Warning
    }

/**
 * The string resource that explains [warning] to TalkBack, naming an earlier
 * hop's admission as that server's report. Pure, so it unit-tests without
 * Compose.
 */
@StringRes
internal fun inboundTlsDescriptionRes(warning: InboundTlsWarning): Int =
    when (warning) {
        is InboundTlsWarning.Plaintext ->
            when (warning.hop) {
                InboundTlsWarning.Hop.Last -> R.string.inbound_tls_plaintext_description
                InboundTlsWarning.Hop.Earlier -> R.string.inbound_tls_earlier_plaintext_description
            }
        is InboundTlsWarning.Weak ->
            when {
                warning.hop == InboundTlsWarning.Hop.Earlier -> R.string.inbound_tls_earlier_weak_description
                warning.isShortKeyOnly -> R.string.inbound_tls_short_key_description
                else -> R.string.inbound_tls_weak_description
            }
    }

/** "1.2" reads as "TLS 1.2"; a non-TLS token ("SSLv3") as itself. */
internal fun inboundTlsProtocolName(version: String): String =
    if (version.firstOrNull()?.isDigit() ==
        true
    ) {
        "TLS $version"
    } else {
        version
    }

@Composable
private fun inboundTlsDescription(warning: InboundTlsWarning): String {
    val res = inboundTlsDescriptionRes(warning)
    return when (warning) {
        is InboundTlsWarning.Plaintext -> stringResource(res)
        is InboundTlsWarning.Weak ->
            if (res == R.string.inbound_tls_short_key_description) {
                stringResource(res, warning.version, warning.bits ?: 0)
            } else {
                stringResource(res, inboundTlsProtocolName(warning.version))
            }
    }
}

// -------------------------------------------------------------- attachments

@Composable
private fun AttachmentRow(
    attachments: List<Attachment>,
    downloading: Set<Int>,
    onOpen: (Attachment) -> Unit,
) {
    LazyRow(
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp),
    ) {
        items(attachments, key = { it.id }) { attachment ->
            AssistChip(
                onClick = { onOpen(attachment) },
                label = {
                    Text(
                        text = attachment.name ?: stringResource(R.string.attachment_unnamed),
                        style = MaterialTheme.typography.labelMedium,
                    )
                },
                leadingIcon = {
                    if (attachment.id in downloading) {
                        CircularProgressIndicator(
                            strokeWidth = 2.dp,
                            modifier = Modifier.width(16.dp),
                        )
                    } else {
                        Text(text = "📎")
                    }
                },
            )
        }
    }
}

// --------------------------------------------------------------------- body

/**
 * Hardened HTML rendering, mirroring the plan's WKWebView-equivalent
 * posture: no JavaScript, remote loads blocked until the per-message
 * opt-in, all navigation swallowed. A user tap on a link (the only
 * gestured navigation with JavaScript off) is surfaced via [onLinkTap]
 * instead of being silently dropped. A lost renderer is handled by
 * [RendererRecovery] rather than taking the app down.
 */
@Composable
internal fun HtmlBody(
    html: String,
    allowRemoteContent: Boolean,
    onLinkTap: (String) -> Unit,
    modifier: Modifier = Modifier,
    /** Where to scroll to once the document has laid out, as a fraction of the scrollable height. */
    restoreFraction: Float? = null,
    /** Reports the scroll position as a fraction while the reader is scrolled; null = no capture. */
    onScrollFraction: ((Float) -> Unit)? = null,
) {
    val currentOnLinkTap by rememberUpdatedState(onLinkTap)
    val currentOnScroll by rememberUpdatedState(onScrollFraction)
    val currentRestore by rememberUpdatedState(restoreFraction)
    val recovery = remember(html) { RendererRecovery() }
    val currentRecovery by rememberUpdatedState(recovery)
    if (recovery.gaveUp) {
        RendererGoneNotice(onRetry = recovery::retry, modifier = modifier)
        return
    }
    key(recovery.generation) {
        AndroidView(
            modifier = modifier,
            factory = { context ->
                WebView(context).apply {
                    settings.javaScriptEnabled = false
                    settings.blockNetworkLoads = true
                    settings.allowFileAccess = false
                    settings.allowContentAccess = false
                    webViewClient =
                        object : WebViewClient() {
                            override fun shouldOverrideUrlLoading(
                                view: WebView?,
                                request: WebResourceRequest?,
                            ): Boolean {
                                // Gesture-gated so a meta refresh can't pop the menu.
                                if (request?.hasGesture() == true) {
                                    currentOnLinkTap(request.url.toString())
                                }
                                return true
                            }

                            override fun onPageFinished(
                                view: WebView?,
                                url: String?,
                            ) {
                                // The layout settles after this callback; try a few times.
                                val target = currentRestore ?: return
                                view?.let { restoreScrollFraction(it, target, attemptsLeft = 5) }
                            }

                            override fun onRenderProcessGone(
                                view: WebView?,
                                detail: RenderProcessGoneDetail?,
                            ): Boolean = currentRecovery.onRenderProcessGone(detail?.didCrash() == true)
                        }
                    setOnScrollChangeListener { view, _, scrollY, _, _ ->
                        val range = (view as WebView).scrollRange()
                        if (range > 0) currentOnScroll?.invoke((scrollY.toFloat() / range).coerceIn(0f, 1f))
                    }
                }
            },
            update = { webView ->
                webView.settings.blockNetworkLoads = !allowRemoteContent
                // Reload only when the document actually changed; unrelated
                // recompositions (the link sheet opening, flag toggles) must
                // not reset the reading position.
                val loadKey = allowRemoteContent to html
                if (webView.tag != loadKey) {
                    webView.tag = loadKey
                    webView.loadDataWithBaseURL(null, html, "text/html", "utf-8", null)
                }
            },
            onRelease = { it.destroy() },
        )
    }
}

/** Shown in place of the body when its renderer crashed again after the silent remount. */
@Composable
private fun RendererGoneNotice(
    onRetry: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(modifier = modifier.padding(24.dp)) {
        Text(
            stringResource(R.string.web_renderer_gone_title),
            style = MaterialTheme.typography.titleMedium,
        )
        Text(
            stringResource(R.string.web_renderer_gone_body),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(top = 8.dp),
        )
        TextButton(onClick = onRetry) { Text(stringResource(R.string.retry)) }
    }
}

/** The scrollable height in view pixels: the laid-out content beyond the viewport. */
private fun WebView.scrollRange(): Int = (contentHeight * scale).toInt() - height

private fun restoreScrollFraction(
    view: WebView,
    fraction: Float,
    attemptsLeft: Int,
) {
    val range = view.scrollRange()
    if (range > 0) {
        view.scrollTo(0, (range * fraction).toInt())
    } else if (attemptsLeft > 0) {
        view.postDelayed({ restoreScrollFraction(view, fraction, attemptsLeft - 1) }, 120)
    }
}
