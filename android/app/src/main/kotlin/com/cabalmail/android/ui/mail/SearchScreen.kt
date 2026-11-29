package com.cabalmail.android.ui.mail

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TextField
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import com.cabalmail.android.R
import com.cabalmail.android.ui.theme.FlagToggle
import com.cabalmail.android.ui.theme.LocalFlagPalette
import com.cabalmail.kit.models.Envelope
import com.cabalmail.kit.models.RssItem

/**
 * Search, over mail and the feeds (`docs/1.x/post-wave-3/android-parity.md`,
 * leg L7). Under the field sits the control that says what the search
 * covers: All, Mail or Feeds. Mail is the cross-folder results list (plan
 * §4.2a): results reuse the message row, and each carries its source
 * folder so taps and swipes route correctly. Feeds is every matching
 * article downloaded to this device, and All a section for each
 * ([SearchSectionedResults]).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SearchScreen(
    state: SearchUiState,
    viewModel: SearchViewModel,
    /** Chooses the words of the line that says mail could not be searched. */
    online: Boolean,
    bimiLookup: suspend (String) -> String?,
    /** Deployment mail domains, for the row's delivered-to address. */
    mailDomains: List<String>,
    onOpenMessage: (Envelope) -> Unit,
    onOpenItem: (RssItem) -> Unit,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var pendingPurge by remember { mutableStateOf<Envelope?>(null) }
    val focusManager = LocalFocusManager.current
    // Back online with mail unanswered: ask again without a tap.
    LaunchedEffect(online) {
        if (online && state.mailFailure != null) {
            if (state.results.isEmpty()) viewModel.retryMail() else viewModel.retryMailPage()
        }
    }

    Scaffold(
        modifier = modifier.fillMaxSize(),
        topBar = {
            TopAppBar(
                title = {
                    TextField(
                        value = state.query,
                        onValueChange = viewModel::setQuery,
                        placeholder = { Text(stringResource(R.string.search_hint)) },
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                        keyboardActions =
                            KeyboardActions(
                                onSearch = {
                                    // The keyboard goes with the field's focus: it would cover
                                    // the second section of the results it has just asked for.
                                    focusManager.clearFocus()
                                    viewModel.search()
                                },
                            ),
                        modifier = Modifier.fillMaxWidth(),
                    )
                },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(
                            Icons.AutoMirrored.Filled.ArrowBack,
                            contentDescription = stringResource(R.string.back),
                        )
                    }
                },
                actions = {
                    IconButton(onClick = { viewModel.setShowFilters(true) }) {
                        Icon(
                            Icons.AutoMirrored.Filled.List,
                            contentDescription = stringResource(R.string.search_filters),
                        )
                    }
                },
            )
        },
    ) { innerPadding ->
        Column(modifier = Modifier.padding(innerPadding).fillMaxSize()) {
            SearchMediumBar(medium = state.medium, onPick = viewModel::pick)
            state.error?.let { message ->
                Text(
                    text = message,
                    color = MaterialTheme.colorScheme.error,
                    style = MaterialTheme.typography.bodyMedium,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                )
            }
            // A list that began afresh (a search, a pick) opens at its top.
            key(state.listEpoch) {
                if (state.medium == SearchMedium.MAIL) {
                    MailResults(
                        state = state,
                        viewModel = viewModel,
                        online = online,
                        bimiLookup = bimiLookup,
                        mailDomains = mailDomains,
                        onOpenMessage = onOpenMessage,
                        onConfirmPurge = { pendingPurge = it },
                    )
                } else {
                    SearchSectionedResults(
                        state = state,
                        viewModel = viewModel,
                        online = online,
                        mailRow = { envelope ->
                            MailResultRow(
                                envelope = envelope,
                                viewModel = viewModel,
                                bimiLookup = bimiLookup,
                                mailDomains = mailDomains,
                                onOpenMessage = onOpenMessage,
                                onConfirmPurge = { pendingPurge = it },
                            )
                        },
                        onOpenItem = onOpenItem,
                    )
                }
            }
        }
    }

    if (state.showFilters) {
        SearchFilterSheet(state = state, viewModel = viewModel)
    }

    pendingPurge?.let { envelope ->
        PurgeConfirmDialog(
            count = 1,
            onConfirm = {
                viewModel.dispose(envelope)
                pendingPurge = null
            },
            onDismiss = { pendingPurge = null },
        )
    }
}

/** The control under the search field: what the search covers. There from the moment the screen opens. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SearchMediumBar(
    medium: SearchMedium,
    onPick: (SearchMedium) -> Unit,
) {
    val description = stringResource(R.string.search_medium_description)
    SingleChoiceSegmentedButtonRow(
        modifier =
            Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 4.dp)
                .semantics { contentDescription = description },
    ) {
        SearchMedium.entries.forEachIndexed { index, entry ->
            SegmentedButton(
                selected = medium == entry,
                onClick = { onPick(entry) },
                shape = SegmentedButtonDefaults.itemShape(index = index, count = SearchMedium.entries.size),
            ) {
                Text(
                    stringResource(
                        when (entry) {
                            SearchMedium.ALL -> R.string.search_medium_all
                            SearchMedium.MAIL -> R.string.nav_mail
                            SearchMedium.FEEDS -> R.string.nav_feeds
                        },
                    ),
                )
            }
        }
    }
}

/** A line that says mail could not be had, with the way to ask again. */
@Composable
internal fun SearchNoticeLine(
    text: String,
    isError: Boolean,
    action: String? = null,
    onAction: () -> Unit = {},
) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp, top = 8.dp, bottom = 8.dp),
    ) {
        Text(
            text = text,
            color = if (isError) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
            style = MaterialTheme.typography.bodyMedium,
            modifier = Modifier.weight(1f),
        )
        if (action != null) {
            TextButton(onClick = onAction) { Text(action) }
        }
    }
}

/**
 * The words for a mail search that failed. Offline it is the connection
 * that is missing; online, where that would be wrong, it is what the
 * failure itself said. With rows on screen it is the next page that
 * failed.
 */
@Composable
internal fun mailFailureText(
    message: String,
    online: Boolean,
    hasRows: Boolean,
): String =
    when {
        hasRows -> stringResource(R.string.search_mail_more_failed)
        online -> message
        else -> stringResource(R.string.search_mail_offline)
    }

/** One message among the results, in the Mail list and in All's Mail section alike. */
@Composable
private fun MailResultRow(
    envelope: Envelope,
    viewModel: SearchViewModel,
    bimiLookup: suspend (String) -> String?,
    mailDomains: List<String>,
    onOpenMessage: (Envelope) -> Unit,
    onConfirmPurge: (Envelope) -> Unit,
) {
    CrossFolderMailRow(
        envelope = envelope,
        bimiLookup = bimiLookup,
        mailDomains = mailDomains,
        onOpen = { onOpenMessage(envelope) },
        onLongClick = { viewModel.toggleDefaultFlag(envelope) },
        onToggleSeen = { viewModel.toggleSeen(envelope) },
        onSetFlag = { slot, value -> viewModel.setFlagOn(envelope, slot, value) },
        onDispose = { viewModel.dispose(envelope) },
        onConfirmPurge = { onConfirmPurge(envelope) },
    )
}

/** The Mail scope: the results list as it has always been, with its "Searched ..." line and its paging. */
@Composable
private fun MailResults(
    state: SearchUiState,
    viewModel: SearchViewModel,
    online: Boolean,
    bimiLookup: suspend (String) -> String?,
    mailDomains: List<String>,
    onOpenMessage: (Envelope) -> Unit,
    onConfirmPurge: (Envelope) -> Unit,
) {
    LazyColumn(modifier = Modifier.fillMaxSize()) {
        if (state.mailFailure != null && state.results.isEmpty()) {
            item(key = "mail-failure") {
                SearchNoticeLine(
                    text = mailFailureText(state.mailFailure, online, hasRows = false),
                    isError = online,
                    action = stringResource(R.string.retry),
                    onAction = viewModel::retryMail,
                )
            }
        }
        val scope = searchScope(state.foldersSearched, state.searchedFolderOnly, viewModel.scopeFolder)
        if (state.searched && !state.searching && state.results.isEmpty() && state.mailFailure == null) {
            item {
                Column(modifier = Modifier.padding(16.dp)) {
                    Text(
                        text = stringResource(R.string.search_no_results),
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.outline,
                    )
                    scope?.let {
                        Text(
                            text = searchScopeEmptyNote(it),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.padding(top = 8.dp),
                        )
                    }
                }
            }
        }
        if (state.searched && state.results.isNotEmpty() && scope != null) {
            item(key = "search-scope") {
                Text(
                    text = searchScopeLabel(scope),
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                )
            }
        }
        items(state.results, key = { "${it.folder}/${it.id}" }) { envelope ->
            Column(modifier = Modifier.animateRowRemoval(this)) {
                MailResultRow(
                    envelope = envelope,
                    viewModel = viewModel,
                    bimiLookup = bimiLookup,
                    mailDomains = mailDomains,
                    onOpenMessage = onOpenMessage,
                    onConfirmPurge = onConfirmPurge,
                )
                HorizontalDivider()
            }
        }
        if (state.searching || (state.cursor != null && state.mailFailure == null)) {
            item {
                if (state.searching) {
                    CircularProgressIndicator(modifier = Modifier.padding(16.dp))
                } else {
                    // Reaching this sentinel row pulls the next page.
                    LaunchedEffect(state.cursor) { viewModel.loadMore() }
                    Text(
                        text = stringResource(R.string.search_loading_more),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.outline,
                        modifier = Modifier.padding(16.dp),
                    )
                }
            }
        }
        if (state.mailFailure != null && state.results.isNotEmpty()) {
            // The next page failed: the rows stay, and the line stands where the page would have.
            item(key = "mail-more-failure") {
                SearchNoticeLine(
                    text = mailFailureText(state.mailFailure, online, hasRows = true),
                    isError = online,
                    action = stringResource(R.string.retry),
                    onAction = viewModel::retryMailPage,
                )
            }
        }
    }
}

/**
 * A message's row in a list that spans folders (Search, the Flagged view):
 * the row names its source folder, and its swipes act there. The dispose
 * resolves against the row's own folder, not a screen's: inside Trash it
 * is a purge, which [onConfirmPurge] puts to the user first, and anywhere
 * else [onDispose] runs at once.
 */
@Composable
internal fun CrossFolderMailRow(
    envelope: Envelope,
    bimiLookup: suspend (String) -> String?,
    mailDomains: List<String>,
    onOpen: () -> Unit,
    onLongClick: () -> Unit,
    onToggleSeen: () -> Unit,
    onSetFlag: (slot: String, value: Boolean) -> Unit,
    onDispose: () -> Unit,
    onConfirmPurge: () -> Unit,
    /** Whether the message is the one open in a pane beside the list. */
    highlighted: Boolean = false,
) {
    val disposeIntent = standardDisposeIntent(envelope.folder.orEmpty())
    val rowColor =
        if (highlighted) {
            MaterialTheme.colorScheme.primary
                .copy(alpha = 0.12f)
                .compositeOver(MaterialTheme.colorScheme.surface)
        } else {
            MaterialTheme.colorScheme.surface
        }
    SwipeRow(
        isSeen = envelope.isSeen,
        flags = envelope.flags,
        onToggleSeen = onToggleSeen,
        onSetFlag = onSetFlag,
        onDispose = { if (disposeIntent == DisposeIntent.Purge) onConfirmPurge() else onDispose() },
        disposeIntent = disposeIntent,
        containerColor = rowColor,
    ) {
        EnvelopeRow(
            envelope = envelope,
            onClick = onOpen,
            onLongClick = onLongClick,
            folderLabel = envelope.folder,
            bimiLookup = bimiLookup,
            mailDomains = mailDomains,
        )
    }
}

/** "INBOX", "INBOX and Archive", "INBOX, Archive and Sent", "INBOX, Archive, Sent and 2 more". */
@Composable
internal fun searchScopePhrase(scope: SearchScope.Folders): String =
    when {
        scope.more > 0 ->
            pluralStringResource(
                R.plurals.search_scope_and_more,
                scope.more,
                scope.named.joinToString(", "),
                scope.more,
            )
        scope.named.size == 1 -> scope.named.first()
        else ->
            stringResource(
                R.string.search_scope_and,
                scope.named.dropLast(1).joinToString(", "),
                scope.named.last(),
            )
    }

/** The line above the results; leads with the verb so it reads as what was searched, not a property of a row. */
@Composable
private fun searchScopeLabel(scope: SearchScope): String =
    when (scope) {
        is SearchScope.FolderOnly -> stringResource(R.string.search_scope_folder_only, scope.folder)
        is SearchScope.Folders -> stringResource(R.string.search_scope_searched, searchScopePhrase(scope))
    }

/** What the empty state adds, so an exhausted search reads differently from an unasked one. */
@Composable
private fun searchScopeEmptyNote(scope: SearchScope): String =
    when (scope) {
        is SearchScope.FolderOnly -> stringResource(R.string.search_scope_empty_folder_only, scope.folder)
        is SearchScope.Folders -> stringResource(R.string.search_scope_empty, searchScopePhrase(scope))
    }

/** The structured predicates `/search_envelopes` accepts (plan §4.2a). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SearchFilterSheet(
    state: SearchUiState,
    viewModel: SearchViewModel,
) {
    // Under Feeds the sheet offers the four filters an article can pass:
    // Since, Before, Unread and the built-in flag. The rest describe a
    // message.
    val mailFilters = state.medium.coversMail
    ModalBottomSheet(onDismissRequest = { viewModel.setShowFilters(false) }) {
        Column(
            verticalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier.padding(horizontal = 16.dp).padding(bottom = 24.dp),
        ) {
            Text(
                text = stringResource(R.string.search_filters),
                style = MaterialTheme.typography.titleMedium,
            )
            if (mailFilters) {
                MailOnlyTextFilters(state = state, viewModel = viewModel)
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(
                    value = state.filters.since.orEmpty(),
                    onValueChange = { value -> viewModel.updateFilters { it.copy(since = value) } },
                    label = { Text(stringResource(R.string.search_since)) },
                    placeholder = { Text(stringResource(R.string.search_date_hint)) },
                    singleLine = true,
                    modifier = Modifier.weight(1f),
                )
                OutlinedTextField(
                    value = state.filters.before.orEmpty(),
                    onValueChange = { value -> viewModel.updateFilters { it.copy(before = value) } },
                    label = { Text(stringResource(R.string.search_before)) },
                    placeholder = { Text(stringResource(R.string.search_date_hint)) },
                    singleLine = true,
                    modifier = Modifier.weight(1f),
                )
            }
            LabeledCheckbox(
                label = stringResource(R.string.filter_unread),
                checked = state.filters.unread,
                onChange = { value -> viewModel.updateFilters { it.copy(unread = value) } },
            )
            // The server filters on the built-in flag only, so the checkbox
            // carries that flag's name from Settings > Flags.
            LabeledCheckbox(
                label = FlagToggle.systemFlagName(LocalFlagPalette.current),
                checked = state.filters.flagged,
                onChange = { value -> viewModel.updateFilters { it.copy(flagged = value) } },
            )
            if (mailFilters) {
                LabeledCheckbox(
                    label = stringResource(R.string.search_has_attachment),
                    checked = state.filters.hasAttachment,
                    onChange = { value -> viewModel.updateFilters { it.copy(hasAttachment = value) } },
                )
                viewModel.scopeFolder?.let { folder ->
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Switch(checked = state.folderOnly, onCheckedChange = viewModel::setFolderOnly)
                        Text(
                            text = stringResource(R.string.search_this_folder_only, folder),
                            style = MaterialTheme.typography.bodyMedium,
                            modifier = Modifier.padding(start = 8.dp),
                        )
                    }
                }
            }
            Row(
                horizontalArrangement = Arrangement.End,
                modifier = Modifier.fillMaxWidth(),
            ) {
                TextButton(onClick = { viewModel.setShowFilters(false) }) {
                    Text(stringResource(R.string.cancel))
                }
                TextButton(onClick = viewModel::search) {
                    Text(stringResource(R.string.search))
                }
            }
        }
    }
}

/** From, To and Subject: the text filters that describe a message. */
@Composable
private fun MailOnlyTextFilters(
    state: SearchUiState,
    viewModel: SearchViewModel,
) {
    OutlinedTextField(
        value = state.filters.from.orEmpty(),
        onValueChange = { value -> viewModel.updateFilters { it.copy(from = value) } },
        label = { Text(stringResource(R.string.search_from)) },
        singleLine = true,
        modifier = Modifier.fillMaxWidth(),
    )
    OutlinedTextField(
        value = state.filters.to.orEmpty(),
        onValueChange = { value -> viewModel.updateFilters { it.copy(to = value) } },
        label = { Text(stringResource(R.string.search_to)) },
        singleLine = true,
        modifier = Modifier.fillMaxWidth(),
    )
    OutlinedTextField(
        value = state.filters.subject.orEmpty(),
        onValueChange = { value -> viewModel.updateFilters { it.copy(subject = value) } },
        label = { Text(stringResource(R.string.search_subject)) },
        singleLine = true,
        modifier = Modifier.fillMaxWidth(),
    )
}

@Composable
private fun LabeledCheckbox(
    label: String,
    checked: Boolean,
    onChange: (Boolean) -> Unit,
) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Checkbox(checked = checked, onCheckedChange = onChange)
        Text(text = label, style = MaterialTheme.typography.bodyMedium)
    }
}
