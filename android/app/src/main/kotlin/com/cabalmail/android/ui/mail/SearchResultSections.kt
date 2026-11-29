package com.cabalmail.android.ui.mail

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.cabalmail.android.R
import com.cabalmail.android.ui.feeds.FeedItemRow
import com.cabalmail.android.ui.feeds.FeedItemRowMenu
import com.cabalmail.android.ui.feeds.FeedSwipeRow
import com.cabalmail.android.ui.theme.FlagToggle
import com.cabalmail.android.ui.theme.LocalFlagPalette
import com.cabalmail.kit.models.Envelope
import com.cabalmail.kit.models.RssItem
import com.cabalmail.kit.search.FeedSearchPlan
import com.cabalmail.kit.settings.FlagPaletteEntry

/**
 * The results under All and under Feeds (`flags-and-cross-media.md`,
 * decision 17). All is a section for each medium, Mail then Feeds: its
 * name and count, its first matches and a row that moves the control to
 * that medium, where the whole list is. Feeds is every matching article
 * downloaded to this device, newest first, a page at a time.
 *
 * A message's row is the one the Mail list draws ([mailRow]); an
 * article's is the feed list's, with its swipes and its menu. What each
 * section shows is a value ([MailSectionStatus], [FeedSectionStatus]), so
 * the rules are unit-tested apart from this drawing.
 */
@Composable
internal fun SearchSectionedResults(
    state: SearchUiState,
    viewModel: SearchViewModel,
    online: Boolean,
    mailRow: @Composable (Envelope) -> Unit,
    onOpenItem: (RssItem) -> Unit,
) {
    val palette = LocalFlagPalette.current
    val all = state.medium == SearchMedium.ALL
    val mail = if (all) state.mailStatus else MailSectionStatus.NotAsked
    val feed = state.feedStatus
    LazyColumn(modifier = Modifier.fillMaxSize()) {
        if (all && SearchSections.nothingMatched(mail, feed)) {
            item(key = "none") { NothingMatched() }
            return@LazyColumn
        }
        if (all) {
            mailSection(status = mail, online = online, viewModel = viewModel, mailRow = mailRow)
        }
        feedSection(
            status = feed,
            all = all,
            state = state,
            viewModel = viewModel,
            palette = palette,
            onOpenItem = onOpenItem,
        )
    }
}

private fun LazyListScope.mailSection(
    status: MailSectionStatus,
    online: Boolean,
    viewModel: SearchViewModel,
    mailRow: @Composable (Envelope) -> Unit,
) {
    if (status == MailSectionStatus.NotAsked) return
    item(key = "mail-header") {
        val rows = status as? MailSectionStatus.Rows
        SectionHeader(
            title = stringResource(R.string.nav_mail),
            count =
                rows?.let {
                    pluralStringResource(
                        R.plurals.search_count_messages,
                        it.total,
                        SearchSections.countText(it.total, it.truncated),
                    )
                },
        )
    }
    when (status) {
        MailSectionStatus.NotAsked -> Unit
        MailSectionStatus.Searching ->
            item(key = "mail-searching") {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
                ) {
                    CircularProgressIndicator(modifier = Modifier.size(20.dp))
                    Text(
                        text = stringResource(R.string.search_mail_searching),
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(start = 12.dp),
                    )
                }
            }
        is MailSectionStatus.Failed ->
            item(key = "mail-failed") {
                SearchNoticeLine(
                    text = mailFailureText(status.message, online, hasRows = false),
                    isError = online,
                    action = stringResource(R.string.retry),
                    onAction = viewModel::retryMail,
                )
            }
        MailSectionStatus.Empty -> item(key = "mail-empty") { SectionLine(stringResource(R.string.search_mail_empty)) }
        is MailSectionStatus.Rows -> {
            items(status.shown, key = { "mail/${it.folder}/${it.id}" }) { envelope ->
                Column(modifier = Modifier.animateRowRemoval(this)) {
                    mailRow(envelope)
                    HorizontalDivider()
                }
            }
            item(key = "mail-show-all") {
                ShowAllRow(
                    text =
                        pluralStringResource(
                            R.plurals.search_show_all_messages,
                            status.total,
                            SearchSections.countText(status.total, status.truncated),
                        ),
                    onClick = { viewModel.pick(SearchMedium.MAIL) },
                )
            }
        }
    }
}

private fun LazyListScope.feedSection(
    status: FeedSectionStatus,
    all: Boolean,
    state: SearchUiState,
    viewModel: SearchViewModel,
    palette: List<FlagPaletteEntry>,
    onOpenItem: (RssItem) -> Unit,
) {
    if (status == FeedSectionStatus.NotAsked || status == FeedSectionStatus.Loading) return
    item(key = "feed-header") {
        val count =
            (status as? FeedSectionStatus.Rows)?.let {
                pluralStringResource(R.plurals.search_count_articles, it.total, it.total.toString())
            }
        if (all) {
            SectionHeader(title = stringResource(R.string.nav_feeds), count = count)
        } else if (count != null) {
            // Under Feeds the control already names the medium: the count alone.
            SectionLine(count)
        }
    }
    when (status) {
        FeedSectionStatus.NotAsked, FeedSectionStatus.Loading -> Unit
        is FeedSectionStatus.Blocked ->
            item(key = "feed-blocked") {
                SearchNoticeLine(
                    text = blockedText(status.filters, viewModel.scopeFolder),
                    isError = false,
                    action = stringResource(R.string.search_clear_mail_filters),
                    onAction = viewModel::clearMailOnlyFilters,
                )
            }
        FeedSectionStatus.Empty -> {
            item(key = "feed-empty") { SectionLine(stringResource(R.string.search_feeds_empty)) }
            item(key = "feed-coverage") { CoverageLine() }
        }
        is FeedSectionStatus.Rows -> {
            items(status.shown, key = { "feed/${it.id}" }) { item ->
                Column(modifier = Modifier.animateRowRemoval(this)) {
                    FeedResultRow(
                        item = item,
                        state = state,
                        viewModel = viewModel,
                        palette = palette,
                        onOpenItem = onOpenItem,
                    )
                    HorizontalDivider()
                }
            }
            if (all) {
                item(key = "feed-show-all") {
                    ShowAllRow(
                        text =
                            pluralStringResource(
                                R.plurals.search_show_all_articles,
                                status.total,
                                status.total.toString(),
                            ),
                        onClick = { viewModel.pick(SearchMedium.FEEDS) },
                    )
                }
            } else if (state.feedHasMore) {
                item(key = "feed-more") {
                    // Reaching this sentinel row reads the next page from the device.
                    LaunchedEffect(status.shown.size) { viewModel.loadMoreFeed() }
                    Text(
                        text = stringResource(R.string.search_loading_more),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.outline,
                        modifier = Modifier.padding(16.dp),
                    )
                }
            }
            item(key = "feed-coverage") { CoverageLine() }
        }
    }
}

/** A section's name and, once it has rows, how many matched; a heading for a screen reader. */
@Composable
private fun SectionHeader(
    title: String,
    count: String?,
) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier =
            Modifier
                .fillMaxWidth()
                .padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 8.dp)
                .semantics(mergeDescendants = true) { heading() },
    ) {
        Text(
            text = title,
            style = MaterialTheme.typography.titleSmall,
            color = MaterialTheme.colorScheme.primary,
            modifier = Modifier.weight(1f),
        )
        if (count != null) {
            Text(
                text = count,
                style = MaterialTheme.typography.labelMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

/** One quiet line in a section: its count, or that nothing matched. */
@Composable
private fun SectionLine(text: String) {
    Text(
        text = text,
        style = MaterialTheme.typography.bodyMedium,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
    )
}

/** The foot of the feed results: they are this device's downloads, and where to look further back. */
@Composable
private fun CoverageLine() {
    Text(
        text = stringResource(R.string.search_feeds_coverage),
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
    )
}

/** The row at the foot of a section under All: moves the control to that medium, where the whole list is. */
@Composable
private fun ShowAllRow(
    text: String,
    onClick: () -> Unit,
) {
    Text(
        text = text,
        style = MaterialTheme.typography.labelLarge,
        color = MaterialTheme.colorScheme.primary,
        modifier =
            Modifier
                .fillMaxWidth()
                .clickable(role = Role.Button, onClick = onClick)
                .padding(horizontal = 16.dp, vertical = 14.dp),
    )
}

/** Neither medium matched: one placeholder for both sections, with the feeds' coverage. */
@Composable
private fun NothingMatched() {
    Column(modifier = Modifier.padding(16.dp)) {
        Text(
            text = stringResource(R.string.search_none_title),
            style = MaterialTheme.typography.titleMedium,
        )
        Text(
            text = stringResource(R.string.search_none_body),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(top = 4.dp),
        )
        Text(
            text = stringResource(R.string.search_feeds_coverage),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(top = 12.dp),
        )
    }
}

/** "Feeds are not searched while From is set.", naming every filter that stands in the way. */
@Composable
private fun blockedText(
    filters: List<FeedSearchPlan.MailOnlyFilter>,
    scopeFolder: String?,
): String {
    val names =
        filters.map { filter ->
            when (filter) {
                FeedSearchPlan.MailOnlyFilter.FROM -> stringResource(R.string.search_from)
                FeedSearchPlan.MailOnlyFilter.TO -> stringResource(R.string.search_to)
                FeedSearchPlan.MailOnlyFilter.SUBJECT -> stringResource(R.string.search_subject)
                FeedSearchPlan.MailOnlyFilter.HAS_ATTACHMENT -> stringResource(R.string.search_has_attachment)
                FeedSearchPlan.MailOnlyFilter.FOLDER_ONLY ->
                    stringResource(R.string.search_this_folder_only, scopeFolder.orEmpty())
            }
        }
    val list =
        if (names.size <= 1) {
            names.firstOrNull().orEmpty()
        } else {
            stringResource(R.string.search_scope_and, names.dropLast(1).joinToString(", "), names.last())
        }
    return pluralStringResource(R.plurals.search_feeds_blocked, names.size, list)
}

/** An article among the results: the feed list's row, with its feed named, its swipes and its menu. */
@Composable
private fun FeedResultRow(
    item: RssItem,
    state: SearchUiState,
    viewModel: SearchViewModel,
    palette: List<FlagPaletteEntry>,
    onOpenItem: (RssItem) -> Unit,
) {
    // The flag swipe toggles the default flag, the first entry of
    // Settings > Flags, as it does in a feed's own list.
    val flag = FlagToggle.defaultFlag(palette)
    val isFlagSet = item.carries(flag.slot)
    var menuOpen by remember(item.id) { mutableStateOf(false) }
    Box {
        FeedSwipeRow(
            isRead = item.isRead,
            flag = flag,
            isFlagSet = isFlagSet,
            onToggleRead = { viewModel.setRead(item, !item.isRead) },
            onToggleFlag = { viewModel.setFeedFlag(item, flag.slot, !isFlagSet) },
            highlighted = false,
        ) {
            FeedItemRow(
                item = item,
                feedName = state.feedName(item),
                pending = item.id in state.pendingIds,
                onClick = {
                    viewModel.didOpen(item)
                    onOpenItem(item)
                },
                onLongClick = { menuOpen = true },
            )
        }
        FeedItemRowMenu(
            item = item,
            palette = palette,
            expanded = menuOpen,
            onDismiss = { menuOpen = false },
            onSetRead = { viewModel.setRead(item, it) },
            onSetFlag = { slot, isSet -> viewModel.setFeedFlag(item, slot, isSet) },
        )
    }
}
