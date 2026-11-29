package com.cabalmail.android.ui.mail

import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import com.cabalmail.android.AppContainer
import com.cabalmail.android.MailEvent
import com.cabalmail.android.ui.feeds.FeedEvent
import com.cabalmail.android.ui.feeds.FeedEventBus
import com.cabalmail.android.ui.theme.FlagToggle
import com.cabalmail.android.userMessage
import com.cabalmail.kit.models.Envelope
import com.cabalmail.kit.models.RssItem
import com.cabalmail.kit.models.SearchFilters
import com.cabalmail.kit.models.ref
import com.cabalmail.kit.rss.RssItemCursor
import com.cabalmail.kit.rss.RssSearchQuery
import com.cabalmail.kit.rss.RssStore
import com.cabalmail.kit.rss.RssSyncEngine
import com.cabalmail.kit.search.FeedSearchPlan
import com.cabalmail.kit.settings.AppPreferences
import com.cabalmail.kit.settings.MarkAsRead
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

private val DAY_STAMP = Regex("""\d{4}-\d{2}-\d{2}""")

data class SearchUiState(
    /** What the search covers: the control's pick, which opens on the medium the search was opened from. */
    val medium: SearchMedium = SearchMedium.MAIL,
    val query: String = "",
    val filters: SearchFilters = SearchFilters(),
    /** Restrict to the folder this screen was opened from. */
    val folderOnly: Boolean = false,
    /** The search last submitted; null until the first one. Both halves answer this, not the field as typed. */
    val submitted: SearchSubmission? = null,
    /** The mail results loaded so far, in the server's order. */
    val results: List<Envelope> = emptyList(),
    val searching: Boolean = false,
    /** Opaque next-page cursor; null = no further pages. */
    val cursor: String? = null,
    /** The mail half has answered [submitted] (distinguishes "no results" from idle). */
    val searched: Boolean = false,
    val truncated: Boolean = false,
    /** The search the mail half was last asked for; a pick of the control asks again only when it differs from [submitted]. */
    val mailFor: SearchSubmission? = null,
    /** How many messages matched in all, by the server's count, less the rows moved away since. */
    val mailTotal: Int = 0,
    /** The mail search failed, in words; the feed results stand. */
    val mailFailure: String? = null,
    val showFilters: Boolean = false,
    /** A date that is no date, or a write that failed, in words. */
    val error: String? = null,
    /** Folders the last completed search covered, as the server reported them. */
    val foldersSearched: List<String> = emptyList(),
    /** Whether the last completed search was restricted to [SearchViewModel.scopeFolder]. */
    val searchedFolderOnly: Boolean = false,
    /** What the feed half made of [submitted]; null until it has been asked. */
    val feedPlan: FeedSearchPlan? = null,
    /** The matching articles read from the device so far, newest first. */
    val feed: List<RssItem> = emptyList(),
    /** How many downloaded articles match in all. */
    val feedCount: Int = 0,
    val feedHasMore: Boolean = false,
    val feedLoaded: Boolean = false,
    /** Feed titles by subscription id, for an article row's caption. */
    val subscriptionTitles: Map<String, String> = emptyMap(),
    /** Articles with a queued local change (the row's "Change queued" mark). */
    val pendingIds: Set<String> = emptySet(),
    /** Counts the result lists that began afresh (a search, a pick), so the screen scrolls to the top. */
    val listEpoch: Int = 0,
) {
    val mailStatus: MailSectionStatus
        get() =
            when {
                results.isNotEmpty() ->
                    MailSectionStatus.Rows(
                        shown = SearchSections.shown(results, medium),
                        total = maxOf(mailTotal, results.size),
                        truncated = truncated,
                    )
                searching -> MailSectionStatus.Searching
                mailFailure != null -> MailSectionStatus.Failed(mailFailure)
                searched -> MailSectionStatus.Empty
                else -> MailSectionStatus.NotAsked
            }

    val feedStatus: FeedSectionStatus
        get() =
            when (val plan = feedPlan) {
                null, FeedSearchPlan.Nothing -> FeedSectionStatus.NotAsked
                is FeedSearchPlan.Blocked -> FeedSectionStatus.Blocked(plan.filters)
                is FeedSearchPlan.Search ->
                    when {
                        !feedLoaded -> FeedSectionStatus.Loading
                        feed.isEmpty() -> FeedSectionStatus.Empty
                        else ->
                            FeedSectionStatus.Rows(
                                shown = SearchSections.shown(feed, medium),
                                total = maxOf(feedCount, feed.size),
                            )
                    }
            }

    /** The feed an article belongs to: its title, else the article's host. */
    fun feedName(item: RssItem): String =
        subscriptionTitles[item.subscriptionId]?.takeIf { it.isNotEmpty() }
            ?: runCatching { java.net.URI(item.url).host }.getOrNull().orEmpty()
}

/**
 * Where a completed search looked (#1608, parity with the Apple clients'
 * #1433). Cross-folder search covers the subscribed folders except Trash, and
 * "No messages found" alone read as "that mail does not exist" when it only
 * meant "not in the folders searched". The server names those folders on
 * every result; this states them.
 */
internal sealed interface SearchScope {
    /** Restricted to one folder by the filters sheet's toggle. */
    data class FolderOnly(
        val folder: String,
    ) : SearchScope

    /** Cross-folder: the first [named] folders by name, then a count of the rest. */
    data class Folders(
        val named: List<String>,
        val more: Int,
    ) : SearchScope

    companion object {
        /** Past this many names the line costs more width than the names buy. */
        const val NAMED_FOLDER_LIMIT = 3
    }
}

/**
 * The scope of the last completed search, or null when nothing honest can be
 * said (before a search reports, or a cross-folder one reported no folders).
 */
internal fun searchScope(
    foldersSearched: List<String>,
    folderOnly: Boolean,
    anchorFolder: String?,
): SearchScope? {
    if (folderOnly) {
        val folder = foldersSearched.firstOrNull() ?: anchorFolder ?: return null
        return SearchScope.FolderOnly(folder)
    }
    if (foldersSearched.isEmpty()) {
        return null
    }
    return if (foldersSearched.size <= SearchScope.NAMED_FOLDER_LIMIT) {
        SearchScope.Folders(foldersSearched, more = 0)
    } else {
        SearchScope.Folders(
            foldersSearched.take(SearchScope.NAMED_FOLDER_LIMIT),
            more = foldersSearched.size - SearchScope.NAMED_FOLDER_LIMIT,
        )
    }
}

/**
 * Search, over mail and the feeds (`docs/1.x/post-wave-3/android-parity.md`,
 * leg L7; `flags-and-cross-media.md`, decision 17).
 *
 * The mail half is structured predicates over `/search_envelopes`,
 * cross-folder by default (server side: subscribed folders minus Trash,
 * merged newest-first), with opaque-cursor paging; every result carries its
 * source folder so per-row operations route there. The feed half is the
 * device's own index of downloaded articles, in every subscribed feed
 * ([RssStore.searchItems]).
 *
 * A search runs when it is submitted, and only the halves [SearchUiState.medium]
 * covers: under Feeds nothing is sent to the server, and under Mail the
 * feed store is not read. A pick of the control runs the mail half only
 * if it does not already hold the submitted search, and reads the feed
 * half again, which is a read of the device. The pick lasts as long as
 * the screen does; nothing is stored.
 *
 * Takes narrow collaborators rather than the container, so it unit-tests
 * against a scripted [SearchMail] and the kit's in-memory store.
 */
class SearchViewModel(
    private val mail: SearchMail,
    private val store: RssStore,
    private val engine: suspend () -> RssSyncEngine,
    private val feedEvents: FeedEventBus,
    mailEvents: SharedFlow<MailEvent>,
    private val preferences: StateFlow<AppPreferences>,
    /** Folder the search was opened from; enables "this folder only". */
    val scopeFolder: String?,
    /** The medium of the screen the search was opened from, or All from the Flagged view. */
    front: SearchMedium,
) : ViewModel() {
    private val mutableState = MutableStateFlow(SearchUiState(medium = front))
    val state: StateFlow<SearchUiState> = mutableState.asStateFlow()

    /**
     * The mail request in flight. A search from its first page cancels it,
     * so a reply to a search that has been replaced never lands.
     */
    private var mailJob: Job? = null

    /** A read of the next page of articles is under way. */
    private var feedPaging = false

    /**
     * Messages with a dispose in flight; a repeat request is dropped so a
     * message is never moved twice concurrently (Dovecot would land two
     * copies in the destination).
     */
    private val disposing = mutableSetOf<Pair<String, Long>>()

    /** Folders a result has left since the mail half last answered: a failed write there means read again. */
    private val departedFrom = mutableSetOf<String>()

    init {
        // A reader opened from the results, or the folder's own list
        // underneath, changes a message: the results follow.
        viewModelScope.launch {
            mailEvents.collect { event ->
                when (event) {
                    is MailEvent.FlagChanged -> patchFlags(event.folder, event.uids, event.flag, event.value)
                    is MailEvent.Removed -> dropResults(event.folder, event.uids)
                    is MailEvent.Reconcile -> reconcile(event.folder)
                    is MailEvent.FolderListChanged -> Unit
                }
            }
        }
        viewModelScope.launch {
            feedEvents.events.collect { event ->
                when (event) {
                    is FeedEvent.ItemChanged -> patchFeed(event.item)
                    FeedEvent.Changed, FeedEvent.CatalogChanged ->
                        if (mutableState.value.medium.coversFeeds && mutableState.value.feedLoaded) readFeed()
                }
            }
        }
    }

    fun setQuery(query: String) {
        mutableState.update { it.copy(query = query) }
    }

    fun updateFilters(transform: (SearchFilters) -> SearchFilters) {
        mutableState.update { it.copy(filters = transform(it.filters)) }
    }

    fun setFolderOnly(folderOnly: Boolean) {
        mutableState.update { it.copy(folderOnly = folderOnly) }
    }

    fun setShowFilters(show: Boolean) {
        mutableState.update { it.copy(showFilters = show) }
    }

    fun dismissError() {
        mutableState.update { it.copy(error = null) }
    }

    /**
     * Submits the search as typed: both halves start over, and the ones
     * the medium covers run. The keyboard's Search key and the filter
     * sheet's Search button both come here.
     */
    fun search() {
        val current = mutableState.value
        val dates = listOfNotNull(current.filters.since, current.filters.before).filter { it.isNotBlank() }
        if (dates.any { !DAY_STAMP.matches(it.trim()) }) {
            mutableState.update { it.copy(error = "Dates must be YYYY-MM-DD") }
            return
        }
        val submission =
            SearchSubmission(
                text = current.query.trim(),
                filters = sanitized(current.filters),
                folderOnly = current.folderOnly && scopeFolder != null,
            )
        mailJob?.cancel()
        departedFrom.clear()
        mutableState.update {
            it.copy(
                submitted = submission,
                results = emptyList(),
                searching = false,
                cursor = null,
                searched = false,
                truncated = false,
                mailFor = null,
                mailTotal = 0,
                mailFailure = null,
                showFilters = false,
                error = null,
                foldersSearched = emptyList(),
                feedPlan = null,
                feed = emptyList(),
                feedCount = 0,
                feedHasMore = false,
                feedLoaded = false,
                pendingIds = emptySet(),
                listEpoch = it.listEpoch + 1,
            )
        }
        run()
    }

    /**
     * Moves the control. The pick is for the visit to this screen. With a
     * search submitted, the halves the new medium covers answer it: mail
     * from what is loaded when it already holds that search, the feeds by
     * a fresh read.
     */
    fun pick(medium: SearchMedium) {
        if (mutableState.value.medium == medium) return
        mutableState.update { it.copy(medium = medium, listEpoch = it.listEpoch + 1) }
        run()
    }

    /** Runs the halves of the submitted search that the medium covers and that are not already answered. */
    private fun run() {
        val current = mutableState.value
        val submission = current.submitted ?: return
        if (current.medium.coversMail && current.mailFor != submission) fetchPage(reset = true)
        if (current.medium.coversFeeds) viewModelScope.launch { readFeed() }
    }

    /** Fetches the next page of mail; no-op while a fetch is in flight or at the end. */
    fun loadMore() {
        val current = mutableState.value
        if (current.searching || current.cursor == null || !current.medium.coversMail) {
            return
        }
        fetchPage(reset = false)
    }

    /** Retry on the line that says mail could not be searched: the search again from its first page. */
    fun retryMail() {
        val current = mutableState.value
        if (current.searching || current.submitted == null || !current.medium.coversMail) return
        fetchPage(reset = true)
    }

    /** Retry on the line that stands where the next page of mail would have: that page again. */
    fun retryMailPage() {
        val current = mutableState.value
        if (current.searching || !current.medium.coversMail) return
        fetchPage(reset = current.cursor == null)
    }

    /**
     * The end of the article list came on screen: the page after it. The
     * list asks again the moment the new rows are drawn, so the read is
     * over, as far as this guard goes, in the same turn the rows land; the
     * bookkeeping that follows them must not hold the next page off.
     */
    fun loadMoreFeed() {
        val current = mutableState.value
        if (feedPaging || !current.feedHasMore || current.medium != SearchMedium.FEEDS) return
        feedPaging = true
        viewModelScope.launch {
            try {
                readFeedRows(more = true)
            } finally {
                feedPaging = false
            }
            refreshPendingMarks()
        }
    }

    /**
     * The blocked line's button: every filter only a message can pass is
     * put back to its default, and the search runs again, so both halves
     * answer.
     */
    fun clearMailOnlyFilters() {
        mutableState.update {
            it.copy(filters = FeedSearchPlan.clearingMailOnly(it.filters), folderOnly = false)
        }
        search()
    }

    private fun fetchPage(reset: Boolean) {
        val submission = mutableState.value.submitted ?: return
        if (reset) {
            mailJob?.cancel()
            departedFrom.clear()
        }
        val job =
            viewModelScope.launch {
                // Rows already on screen stay until the new first page
                // lands, so a search asked again (a failed write, Retry)
                // loses nothing if it fails too.
                mutableState.update { it.copy(searching = true, mailFailure = null, mailFor = submission) }
                try {
                    val result =
                        mail.search(
                            text = submission.text.takeIf { it.isNotEmpty() },
                            filters = submission.filters,
                            folder = scopeFolder.takeIf { submission.folderOnly },
                            cursor = if (reset) null else mutableState.value.cursor,
                        )
                    mutableState.update { state ->
                        val loaded = if (reset) result.envelopes else appendPage(state.results, result.envelopes)
                        state.copy(
                            results = loaded,
                            cursor = result.nextCursor,
                            truncated = result.truncated,
                            searching = false,
                            searched = true,
                            mailTotal = if (reset) result.totalEstimate else state.mailTotal,
                            foldersSearched = if (reset) result.foldersSearched else state.foldersSearched,
                            searchedFolderOnly = if (reset) submission.folderOnly else state.searchedFolderOnly,
                        )
                    }
                } catch (exception: Exception) {
                    if (exception is CancellationException) throw exception
                    mutableState.update {
                        it.copy(searching = false, mailFailure = userMessage(exception, "Search failed"))
                    }
                }
            }
        mailJob = job
    }

    private fun sanitized(filters: SearchFilters): SearchFilters =
        filters.copy(
            from = filters.from?.trim()?.takeIf { it.isNotEmpty() },
            to = filters.to?.trim()?.takeIf { it.isNotEmpty() },
            subject = filters.subject?.trim()?.takeIf { it.isNotEmpty() },
            since = filters.since?.trim()?.takeIf { it.isNotEmpty() },
            before = filters.before?.trim()?.takeIf { it.isNotEmpty() },
        )

    /** Reads the feed half again from the top, as many rows as are loaded, then the rows' queued marks. */
    private suspend fun readFeed() {
        readFeedRows(more = false)
        refreshPendingMarks()
    }

    /**
     * Reads the feed half from the device: again from the top, as many
     * rows as are loaded, or with [more] the page after them. A search
     * that only a message can pass, or that asks nothing, reads nothing.
     * Putting the rows on screen is the last thing it does.
     */
    private suspend fun readFeedRows(more: Boolean) {
        val current = mutableState.value
        val submission = current.submitted ?: return
        val plan = FeedSearchPlan.of(submission.text, submission.filters, submission.folderOnly)
        if (plan !is FeedSearchPlan.Search) {
            mutableState.update {
                it.copy(feedPlan = plan, feed = emptyList(), feedCount = 0, feedHasMore = false, feedLoaded = true)
            }
            return
        }
        val after = if (more) current.feed.lastOrNull()?.let(RssItemCursor::after) else null
        val limit = if (more) RssSearchQuery.PAGE_SIZE else maxOf(current.feed.size, RssSearchQuery.PAGE_SIZE)
        val rows = runCatching { store.searchItems(plan.search, limit, after) }.getOrNull() ?: return
        val count = runCatching { store.searchItemCount(plan.search) }.getOrDefault(current.feedCount)
        val titles =
            runCatching { store.subscriptions().associate { it.subscriptionId to it.displayTitle } }
                .getOrDefault(current.subscriptionTitles)
        // A search submitted while the device was being read asked for another list.
        if (mutableState.value.submitted != submission) return
        mutableState.update { state ->
            state.copy(
                feedPlan = plan,
                feed = if (more) state.feed + rows.filterNot { row -> state.feed.any { it.id == row.id } } else rows,
                feedCount = count,
                feedHasMore = rows.size == limit,
                feedLoaded = true,
                subscriptionTitles = titles,
            )
        }
    }

    // --------------------------------------------- a message's row
    // Results span folders, so every operation routes through the
    // envelope's own source folder.

    fun toggleSeen(envelope: Envelope) {
        setFlag(envelope, SEEN, !envelope.isSeen)
    }

    /**
     * Sets or clears the default flag, the first entry of Settings > Flags
     * (a result row's long-press).
     */
    fun toggleDefaultFlag(envelope: Envelope) {
        val flag = FlagToggle.defaultFlag(preferences.value.flagPalette)
        setFlag(envelope, flag.slot, !flag.isSetIn(envelope.flags))
    }

    /** Sets or clears one flag by its slot (the flag swipe passes the default flag's). */
    fun setFlagOn(
        envelope: Envelope,
        slot: String,
        value: Boolean,
    ) {
        setFlag(envelope, slot, value)
    }

    /**
     * The dispose action for one result, resolved through the same
     * [DisposeIntent] the message list and the reader use, against the
     * result's own source folder: archive/trash move, restore to the inbox
     * from Archive (archiving there would move the message onto its own
     * folder), or (post-confirmation) purge from Trash.
     */
    fun dispose(envelope: Envelope) {
        val folder = envelope.folder ?: return
        val target = DisposeIntent.standard(preferences.value.disposeAction, folder).moveTarget
        if (!disposing.add(folder to envelope.id)) {
            return
        }
        // Optimistic: the result row leaves, and the section's count with
        // it, before the server confirms.
        dropResults(folder, setOf(envelope.id))
        viewModelScope.launch {
            try {
                if (target == null) {
                    mail.purge(folder, envelope.id)
                } else {
                    mail.move(folder, envelope.id, target.destination, target.markSeen)
                }
            } catch (exception: Exception) {
                if (exception is CancellationException) throw exception
                mutableState.update { it.copy(error = userMessage(exception, "Could not move message")) }
                reconcile(folder)
            } finally {
                disposing.remove(folder to envelope.id)
            }
        }
    }

    private fun setFlag(
        envelope: Envelope,
        flag: String,
        value: Boolean,
    ) {
        val folder = envelope.folder ?: return
        val flags =
            if (value) {
                (envelope.flags + flag).distinct()
            } else {
                envelope.flags.filterNot { it.equals(flag, ignoreCase = true) }
            }
        val patched = envelope.copy(flags = flags)
        // Optimistic: the row changes before the server confirms.
        patchFlags(folder, setOf(envelope.id), flag, value)
        viewModelScope.launch {
            try {
                mail.setFlag(folder, patched, flag, value)
            } catch (exception: Exception) {
                if (exception is CancellationException) throw exception
                mutableState.update { it.copy(error = userMessage(exception, "Could not update flags")) }
                reconcile(folder)
            }
        }
    }

    private fun patchFlags(
        folder: String,
        uids: Set<Long>,
        flag: String,
        value: Boolean,
    ) {
        mutableState.update { state ->
            state.copy(
                results =
                    state.results.map { envelope ->
                        if (envelope.folder != folder || envelope.id !in uids) {
                            envelope
                        } else if (value) {
                            envelope.copy(flags = (envelope.flags + flag).distinct())
                        } else {
                            envelope.copy(flags = envelope.flags.filterNot { it.equals(flag, ignoreCase = true) })
                        }
                    },
            )
        }
    }

    /**
     * Takes messages that have left [folder] out of the results. The count
     * goes down by the rows that went, so the number beside the section
     * stays the number of messages it stands for.
     */
    private fun dropResults(
        folder: String,
        uids: Set<Long>,
    ) {
        mutableState.update { state ->
            val kept = state.results.filterNot { it.folder == folder && it.id in uids }
            val gone = state.results.size - kept.size
            if (gone == 0) {
                state
            } else {
                departedFrom += folder
                state.copy(results = kept, mailTotal = maxOf(state.mailTotal - gone, kept.size))
            }
        }
    }

    /**
     * A write in [folder] failed somewhere, so what the results say about
     * it may be wrong. With mail on screen the search is asked again; under
     * Feeds nothing is sent, and the mail half is asked when it is next
     * picked.
     */
    private fun reconcile(folder: String) {
        val current = mutableState.value
        if (current.submitted == null || current.mailFor != current.submitted) return
        if (current.results.none { it.folder == folder } && folder !in departedFrom) return
        if (current.medium.coversMail) {
            fetchPage(reset = true)
        } else {
            mutableState.update { it.copy(mailFor = null) }
        }
    }

    // --------------------------------------------- an article's row

    fun setRead(
        item: RssItem,
        isRead: Boolean,
    ) {
        val changed = item.copy(isRead = isRead, isReadExplicit = true)
        patchFeed(changed)
        viewModelScope.launch {
            runCatching { engine().setRead(item, isRead) }
            feedEvents.post(FeedEvent.ItemChanged(changed))
            refreshPendingMarks()
        }
    }

    /**
     * Sets or clears one flag of Settings > Flags on an article. Shown at
     * once, then written and sent; afterwards the row is what the store
     * holds, because the server can refuse a flag it no longer lists and
     * the queue then takes it off the item again.
     */
    fun setFeedFlag(
        item: RssItem,
        slot: String,
        isSet: Boolean,
    ) {
        val changed = item.withFlag(slot, isSet)
        patchFeed(changed)
        viewModelScope.launch {
            runCatching { engine().setPaletteFlag(item, slot, isSet) }
            val stored = runCatching { store.item(item.feedId, item.sortKey) }.getOrNull() ?: changed
            patchFeed(stored)
            feedEvents.post(FeedEvent.ItemChanged(stored))
            refreshPendingMarks()
        }
    }

    /** Opening an article marks it read when the feed reader's own preference says so. */
    fun didOpen(item: RssItem) {
        if (preferences.value.effectiveRssMarkAsRead != MarkAsRead.ON_OPEN || item.isRead) return
        setRead(item, true)
    }

    /** Patches one row in place; one that stops matching the search stays until the half is next read. */
    private fun patchFeed(changed: RssItem) {
        mutableState.update { state ->
            state.copy(
                feed =
                    state.feed.map {
                        if (it.id == changed.id) {
                            it.copy(
                                isRead = changed.isRead,
                                isReadExplicit = changed.isReadExplicit,
                                isFavorite = changed.isFavorite,
                                flags = changed.flags,
                            )
                        } else {
                            it
                        }
                    },
            )
        }
    }

    private suspend fun refreshPendingMarks() {
        val pending =
            mutableState.value.feed
                .filter { runCatching { store.hasPending(it.feedId, it.sortKey) }.getOrDefault(false) }
                .map { it.id }
                .toSet()
        mutableState.update { it.copy(pendingIds = pending) }
    }

    companion object {
        private const val SEEN = "\\Seen"

        /**
         * A page appended to what is loaded, less any message already
         * there: the server's cursor is by day, so a page boundary that
         * shifts under mailbox churn can deliver a row twice, and a
         * duplicate would also be a duplicate key for the list.
         */
        internal fun appendPage(
            loaded: List<Envelope>,
            page: List<Envelope>,
        ): List<Envelope> {
            val known = loaded.mapNotNullTo(mutableSetOf()) { it.ref() }
            return loaded + page.filterNot { it.ref() in known }
        }

        fun factory(
            container: AppContainer,
            scopeFolder: String?,
            front: SearchMedium,
        ): ViewModelProvider.Factory =
            viewModelFactory {
                initializer {
                    SearchViewModel(
                        mail = ContainerSearchMail(container),
                        store = container.rssStore,
                        engine = { container.requireRssSync() },
                        feedEvents = container.feedEvents,
                        mailEvents = container.mailEvents.events,
                        preferences = container.preferences.preferences,
                        scopeFolder = scopeFolder,
                        front = front,
                    )
                }
            }
    }
}
