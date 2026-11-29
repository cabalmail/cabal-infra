package com.cabalmail.android.ui.mail

import com.cabalmail.android.MailEvent
import com.cabalmail.android.MailEventBus
import com.cabalmail.android.ui.feeds.FeedEvent
import com.cabalmail.android.ui.feeds.FeedEventBus
import com.cabalmail.kit.models.Envelope
import com.cabalmail.kit.models.RssCatalog
import com.cabalmail.kit.models.RssFolder
import com.cabalmail.kit.models.RssFolderDeleteResult
import com.cabalmail.kit.models.RssFolderUpdate
import com.cabalmail.kit.models.RssItem
import com.cabalmail.kit.models.RssItemFilter
import com.cabalmail.kit.models.RssItemOrder
import com.cabalmail.kit.models.RssItemScope
import com.cabalmail.kit.models.RssItemStateChange
import com.cabalmail.kit.models.RssItemsPage
import com.cabalmail.kit.models.RssMarkAllReadResult
import com.cabalmail.kit.models.RssOpmlExport
import com.cabalmail.kit.models.RssOpmlImportResult
import com.cabalmail.kit.models.RssStateSyncPage
import com.cabalmail.kit.models.RssSubscribeResult
import com.cabalmail.kit.models.RssSubscription
import com.cabalmail.kit.models.RssSubscriptionUpdate
import com.cabalmail.kit.models.RssSyncPage
import com.cabalmail.kit.models.RssUnsubscribeResult
import com.cabalmail.kit.models.SearchFilters
import com.cabalmail.kit.models.SearchResult
import com.cabalmail.kit.rss.InMemoryRssStore
import com.cabalmail.kit.rss.RssClient
import com.cabalmail.kit.rss.RssItemCursor
import com.cabalmail.kit.rss.RssItemSearch
import com.cabalmail.kit.rss.RssStore
import com.cabalmail.kit.rss.RssSyncEngine
import com.cabalmail.kit.search.FeedSearchPlan
import com.cabalmail.kit.settings.AppPreferences
import com.cabalmail.kit.settings.DisposeAction
import com.cabalmail.kit.settings.FlagCriterion
import com.cabalmail.kit.settings.FlagPalette
import com.cabalmail.kit.settings.MarkAsRead
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import java.io.IOException

/**
 * Search's model (`docs/1.x/post-wave-3/android-parity.md`, leg L7)
 * against a scripted mail search and the kit's real feed engine over its
 * in-memory store: which half a submit and a pick run under each scope,
 * what the filters do to each half, what each section has to show, and
 * what a row's writes do.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class SearchViewModelTest {
    private val dispatcher = StandardTestDispatcher()

    @BeforeEach
    fun setUp() {
        Dispatchers.setMain(dispatcher)
    }

    @AfterEach
    fun tearDown() {
        Dispatchers.resetMain()
    }

    private data class Request(
        val text: String?,
        val filters: SearchFilters = SearchFilters(),
        val folder: String? = null,
        val cursor: String? = null,
    )

    private data class FlagWrite(
        val folder: String,
        val uid: Long,
        val flag: String,
        val value: Boolean,
    )

    private data class Move(
        val folder: String,
        val uid: Long,
        val destination: String,
        val markSeen: Boolean,
    )

    /** The mail half as a script: what each search is answered with, and a record of every call. */
    private class ScriptedMail : SearchMail {
        val requests = mutableListOf<Request>()
        val flagWrites = mutableListOf<FlagWrite>()
        val moves = mutableListOf<Move>()
        val purges = mutableListOf<Pair<String, Long>>()

        /** The answer to a search; the default is one empty, final page. */
        var answer: suspend (Request) -> SearchResult = { SearchResult() }
        var writeFailure: Throwable? = null

        /** When set, a write waits on it, so a test can act while one is in flight. */
        var writeGate: CompletableDeferred<Unit>? = null

        override suspend fun search(
            text: String?,
            filters: SearchFilters,
            folder: String?,
            cursor: String?,
        ): SearchResult {
            val request = Request(text, filters, folder, cursor)
            requests += request
            return answer(request)
        }

        override suspend fun setFlag(
            folder: String,
            patched: Envelope,
            flag: String,
            value: Boolean,
        ) {
            flagWrites += FlagWrite(folder, patched.id, flag, value)
            writeGate?.await()
            writeFailure?.let { throw it }
        }

        override suspend fun move(
            folder: String,
            uid: Long,
            destination: String,
            markSeen: Boolean,
        ) {
            moves += Move(folder, uid, destination, markSeen)
            writeGate?.await()
            writeFailure?.let { throw it }
        }

        override suspend fun purge(
            folder: String,
            uid: Long,
        ) {
            purges += folder to uid
            writeGate?.await()
            writeFailure?.let { throw it }
        }
    }

    /** The feed store, counting the searches made of it: under Mail there must be none. */
    private class CountingStore(
        private val inner: InMemoryRssStore,
    ) : RssStore by inner {
        val searches = mutableListOf<Triple<RssItemSearch, Int, RssItemCursor?>>()
        var counts = 0

        /** When set, a search for this text waits on [gate], so a test can act while the device is being read. */
        var gatedText: String? = null
        val gate = CompletableDeferred<Unit>()

        override suspend fun searchItems(
            search: RssItemSearch,
            limit: Int,
            after: RssItemCursor?,
        ): List<RssItem> {
            searches += Triple(search, limit, after)
            val rows = inner.searchItems(search, limit, after)
            if (search.text == gatedText) gate.await()
            return rows
        }

        override suspend fun searchItemCount(search: RssItemSearch): Int {
            counts++
            return inner.searchItemCount(search)
        }

        /** Called when the rows' queued marks are read, which is after the rows have been put on screen. */
        var onPendingRead: (() -> Unit)? = null

        override suspend fun hasPending(
            feedId: String,
            sortKey: String,
        ): Boolean {
            onPendingRead?.also { onPendingRead = null }?.invoke()
            return inner.hasPending(feedId, sortKey)
        }
    }

    /** Records item-state calls; answers syncs with empty pages so the engine's loops end at once. */
    private class RecordingFeedClient : RssClient {
        val stateCalls = mutableListOf<List<RssItemStateChange>>()

        override suspend fun setItemState(changes: List<RssItemStateChange>): Int {
            stateCalls += changes
            return changes.size
        }

        override suspend fun listSubscriptions() = RssCatalog()

        override suspend fun listItems(
            scope: RssItemScope,
            filter: RssItemFilter,
            order: RssItemOrder,
            limit: Int,
            cursor: String?,
        ) = RssItemsPage()

        override suspend fun syncItems(
            subscriptionId: String,
            since: String,
            limit: Int,
        ) = RssSyncPage()

        override suspend fun syncItemStates(
            subscriptionId: String,
            since: String,
            limit: Int,
        ) = RssStateSyncPage()

        override suspend fun markAllRead(scope: RssItemScope): RssMarkAllReadResult = error("unused")

        override suspend fun updateSubscription(
            subscriptionId: String,
            update: RssSubscriptionUpdate,
        ): RssSubscription = error("unused")

        override suspend fun updateRssFolder(
            folderId: String,
            update: RssFolderUpdate,
        ): RssFolder = error("unused")

        override suspend fun subscribe(
            url: String,
            folderId: String?,
        ): RssSubscribeResult = error("unused")

        override suspend fun unsubscribe(subscriptionId: String): RssUnsubscribeResult = error("unused")

        override suspend fun newRssFolder(
            name: String,
            parentFolderId: String?,
            displayOrder: Int?,
        ): RssFolder = error("unused")

        override suspend fun deleteRssFolder(folderId: String): RssFolderDeleteResult = error("unused")

        override suspend fun getItem(
            feedId: String,
            sortKey: String,
        ): RssItem = error("unused")

        override suspend fun importOpml(
            opml: String,
            folderId: String?,
        ): RssOpmlImportResult = error("unused")

        override suspend fun exportOpml(): RssOpmlExport = error("unused")
    }

    private val later = "cabal-flag-01"
    private val builtIn = FlagPalette.SYSTEM_SLOT

    private val mail = ScriptedMail()
    private val memory = InMemoryRssStore()
    private val store = CountingStore(memory)
    private val feedClient = RecordingFeedClient()
    private val engine = RssSyncEngine(feedClient, memory)
    private val feedEvents = FeedEventBus()
    private val mailEvents = MailEventBus()
    private val preferences = MutableStateFlow(AppPreferences())

    private fun model(
        front: SearchMedium = SearchMedium.MAIL,
        folder: String? = null,
    ) = SearchViewModel(
        mail = mail,
        store = store,
        engine = { engine },
        feedEvents = feedEvents,
        mailEvents = mailEvents.events,
        preferences = preferences,
        scopeFolder = folder,
        front = front,
    )

    private fun message(
        uid: Long,
        folder: String = "INBOX",
        flags: List<String> = emptyList(),
    ) = Envelope(id = uid, date = "2026-03-05 08:00:00", folder = folder, flags = flags, subject = "tide $uid")

    private fun article(
        n: Int,
        feedId: String = "f1",
        title: String = "Tide tables $n",
        isRead: Boolean = false,
        isFavorite: Boolean = false,
    ): RssItem {
        val at = "2026-03-01T12:%02d:00+00:00".format(n)
        return RssItem(
            feedId = feedId,
            sortKey = "$at#a$n",
            itemId = "a$n",
            title = title,
            url = "https://example.com/$n",
            publishedAt = at,
            isRead = isRead,
            isReadExplicit = true,
            isFavorite = isFavorite,
        )
    }

    private suspend fun seedFeed(vararg items: RssItem) {
        memory.upsertSubscription(RssSubscription(subscriptionId = "s1", feedId = "f1", customTitle = "Harbour Times"))
        memory.upsertSubscription(RssSubscription(subscriptionId = "s2", feedId = "f2", customTitle = "Tide Watch"))
        memory.upsertItems(items.toList())
    }

    /** A page of [count] messages whose uids count down from [first]. */
    private fun page(
        first: Long,
        count: Int,
        total: Int = count,
        next: String? = null,
        truncated: Boolean = false,
    ) = SearchResult(
        envelopes = (0 until count).map { message(first - it) },
        totalEstimate = total,
        nextCursor = next,
        foldersSearched = listOf("INBOX", "Archive"),
        truncated = truncated,
    )

    private fun SearchViewModel.submit(
        text: String,
        filters: SearchFilters = SearchFilters(),
    ) {
        setQuery(text)
        updateFilters { filters }
        search()
    }

    private val SearchViewModel.mailRows: List<Long> get() = state.value.results.map { it.id }
    private val SearchViewModel.feedRows: List<String> get() = state.value.feed.map { it.itemId }

    // ------------------------------------------------- the scope it opens on

    @Test
    fun `a search opens on the medium of its door, and nothing runs until it is submitted`() =
        runTest(dispatcher) {
            seedFeed(article(1))
            for (front in SearchMedium.entries) {
                val model = model(front)
                model.setQuery("tide")
                advanceUntilIdle()

                assertEquals(front, model.state.value.medium)
                assertEquals(MailSectionStatus.NotAsked, model.state.value.mailStatus)
                assertEquals(FeedSectionStatus.NotAsked, model.state.value.feedStatus)
            }
            assertEquals(emptyList<Request>(), mail.requests)
            assertEquals(0, store.searches.size)
        }

    // ------------------------------------------------- which half a submit runs

    @Test
    fun `under Mail a submit asks the server and does not read the feed store`() =
        runTest(dispatcher) {
            seedFeed(article(1))
            mail.answer = { page(first = 9, count = 2) }

            val model = model(SearchMedium.MAIL)
            model.submit(" tide ")
            advanceUntilIdle()

            assertEquals(listOf(Request("tide")), mail.requests)
            assertEquals(listOf(9L, 8L), model.mailRows)
            assertEquals(listOf("INBOX", "Archive"), model.state.value.foldersSearched)
            assertEquals(0, store.searches.size)
            assertEquals(0, store.counts)
            assertNull(model.state.value.feedPlan)
        }

    @Test
    fun `under Feeds a submit reads the device and sends nothing to the server`() =
        runTest(dispatcher) {
            seedFeed(article(1), article(3), article(2, feedId = "f2"), article(4, title = "Harbour news"))

            val model = model(SearchMedium.FEEDS)
            model.submit("tide")
            advanceUntilIdle()

            assertEquals(emptyList<Request>(), mail.requests)
            assertEquals(listOf("a3", "a2", "a1"), model.feedRows, "every feed, newest first")
            assertEquals(3, model.state.value.feedCount)
            assertEquals(FeedSectionStatus.Rows(model.state.value.feed, 3), model.state.value.feedStatus)
            assertEquals(MailSectionStatus.NotAsked, model.state.value.mailStatus)
            assertEquals(
                "Harbour Times",
                model.state.value.feedName(
                    model.state.value.feed
                        .first(),
                ),
            )
            assertEquals("Tide Watch", model.state.value.feedName(model.state.value.feed[1]))
        }

    @Test
    fun `under All a submit runs both, and each section shows its first five with its count`() =
        runTest(dispatcher) {
            seedFeed(*(1..7).map { article(it) }.toTypedArray())
            mail.answer = { page(first = 20, count = 8, total = 293) }

            val model = model(SearchMedium.ALL)
            model.submit("tide")
            advanceUntilIdle()

            assertEquals(listOf(Request("tide")), mail.requests)
            val mailStatus = model.state.value.mailStatus as MailSectionStatus.Rows
            assertEquals(listOf(20L, 19L, 18L, 17L, 16L), mailStatus.shown.map { it.id })
            assertEquals(293, mailStatus.total)
            assertFalse(mailStatus.truncated)
            val feedStatus = model.state.value.feedStatus as FeedSectionStatus.Rows
            assertEquals(listOf("a7", "a6", "a5", "a4", "a3"), feedStatus.shown.map { it.itemId })
            assertEquals(7, feedStatus.total)
        }

    @Test
    fun `the feed rows show while mail is still out`() =
        runTest(dispatcher) {
            seedFeed(article(1))
            val gate = CompletableDeferred<SearchResult>()
            mail.answer = { gate.await() }

            val model = model(SearchMedium.ALL)
            model.submit("tide")
            advanceUntilIdle()

            assertEquals(MailSectionStatus.Searching, model.state.value.mailStatus)
            assertEquals(listOf("a1"), model.feedRows)

            gate.complete(page(first = 3, count = 1))
            advanceUntilIdle()
            assertEquals(listOf(3L), model.mailRows)
        }

    // ------------------------------------------------------------- a pick

    @Test
    fun `a pick runs the mail half only when it does not hold the submitted search`() =
        runTest(dispatcher) {
            seedFeed(article(1))
            mail.answer = { page(first = 9, count = 6, total = 6) }

            val model = model(SearchMedium.FEEDS)
            model.submit("tide")
            advanceUntilIdle()
            assertEquals(0, mail.requests.size)

            model.pick(SearchMedium.ALL)
            advanceUntilIdle()
            assertEquals(listOf(Request("tide")), mail.requests, "All covers mail, which had not been asked")

            // "Show all" moves the control to Mail: the list is already loaded.
            model.pick(SearchMedium.MAIL)
            advanceUntilIdle()
            model.pick(SearchMedium.ALL)
            advanceUntilIdle()
            assertEquals(1, mail.requests.size)
            assertEquals(5, (model.state.value.mailStatus as MailSectionStatus.Rows).shown.size)
        }

    @Test
    fun `a pick reads the feed half again, and under Mail leaves it alone`() =
        runTest(dispatcher) {
            seedFeed(article(1))
            val model = model(SearchMedium.MAIL)
            model.submit("tide")
            advanceUntilIdle()
            assertEquals(0, store.searches.size)

            model.pick(SearchMedium.FEEDS)
            advanceUntilIdle()
            assertEquals(1, store.searches.size)
            assertEquals(listOf("a1"), model.feedRows)

            // An article arrives while Mail is in front; the next pick finds it.
            model.pick(SearchMedium.MAIL)
            advanceUntilIdle()
            memory.upsertItems(listOf(article(2)))
            feedEvents.post(FeedEvent.Changed)
            advanceUntilIdle()
            assertEquals(1, store.searches.size, "under Mail the feed store is not read")

            model.pick(SearchMedium.ALL)
            advanceUntilIdle()
            assertEquals(listOf("a2", "a1"), model.feedRows)
        }

    @Test
    fun `a pick answers the search that was submitted, not the field as typed since`() =
        runTest(dispatcher) {
            seedFeed(article(1), article(2, title = "Harbour news"))
            val model = model(SearchMedium.FEEDS)
            model.submit("tide")
            advanceUntilIdle()

            model.setQuery("harbour")
            model.pick(SearchMedium.ALL)
            advanceUntilIdle()

            assertEquals(listOf(Request("tide")), mail.requests)
            assertEquals(listOf("a1"), model.feedRows)
        }

    @Test
    fun `a pick with nothing submitted runs nothing, and picking the same medium is no pick`() =
        runTest(dispatcher) {
            seedFeed(article(1))
            val model = model(SearchMedium.MAIL)
            model.setQuery("tide")
            model.pick(SearchMedium.ALL)
            model.pick(SearchMedium.FEEDS)
            advanceUntilIdle()

            assertEquals(0, mail.requests.size)
            assertEquals(0, store.searches.size)
            assertEquals(SearchMedium.FEEDS, model.state.value.medium)

            val epoch = model.state.value.listEpoch
            model.pick(SearchMedium.FEEDS)
            assertEquals(epoch, model.state.value.listEpoch)
        }

    @Test
    fun `submitting the same search again asks both halves again`() =
        runTest(dispatcher) {
            seedFeed(article(1))
            mail.answer = { page(first = 9, count = 1) }
            val model = model(SearchMedium.ALL)
            model.submit("tide")
            advanceUntilIdle()

            memory.upsertItems(listOf(article(2)))
            mail.answer = { page(first = 10, count = 2) }
            model.search()
            advanceUntilIdle()

            assertEquals(2, mail.requests.size)
            assertEquals(listOf(10L, 9L), model.mailRows)
            assertEquals(listOf("a2", "a1"), model.feedRows)
        }

    @Test
    fun `a search and a pick each begin the list afresh`() =
        runTest(dispatcher) {
            val model = model(SearchMedium.ALL)
            val opened = model.state.value.listEpoch
            model.submit("tide")
            val searched = model.state.value.listEpoch
            model.pick(SearchMedium.MAIL)

            assertTrue(searched > opened)
            assertTrue(model.state.value.listEpoch > searched)
        }

    // ------------------------------------------------------------ the filters

    @Test
    fun `the four shared filters narrow both halves`() =
        runTest(dispatcher) {
            seedFeed(
                article(1, isRead = true, isFavorite = true),
                article(2, isFavorite = true),
                article(3),
            )
            val filters = SearchFilters(unread = true, flagged = true, since = " 2026-03-01 ", before = "2026-03-02")

            val model = model(SearchMedium.ALL)
            model.submit("tide", filters)
            advanceUntilIdle()

            val sent = SearchFilters(unread = true, flagged = true, since = "2026-03-01", before = "2026-03-02")
            assertEquals(listOf(Request("tide", sent)), mail.requests)
            assertEquals(
                RssItemSearch(
                    text = "tide",
                    unread = true,
                    flag = FlagCriterion.Slot(builtIn),
                    since = "2026-03-01",
                    before = "2026-03-02",
                ),
                store.searches.single().first,
            )
            assertEquals(listOf("a2"), model.feedRows)
        }

    @Test
    fun `a filter only a message can pass stops the feed half, which names it`() =
        runTest(dispatcher) {
            seedFeed(article(1))
            mail.answer = { page(first = 4, count = 1) }

            val model = model(SearchMedium.ALL)
            model.submit("tide", SearchFilters(hasAttachment = true, from = "harbour"))
            advanceUntilIdle()

            assertEquals(listOf(Request("tide", SearchFilters(hasAttachment = true, from = "harbour"))), mail.requests)
            assertEquals(
                FeedSectionStatus.Blocked(
                    listOf(FeedSearchPlan.MailOnlyFilter.FROM, FeedSearchPlan.MailOnlyFilter.HAS_ATTACHMENT),
                ),
                model.state.value.feedStatus,
            )
            assertEquals(0, store.searches.size, "feeds are not searched at all")
            assertEquals(emptyList<String>(), model.feedRows)
        }

    @Test
    fun `clearing those filters searches both halves again`() =
        runTest(dispatcher) {
            seedFeed(article(1))
            val model = model(SearchMedium.ALL, folder = "Archive")
            model.setFolderOnly(true)
            model.submit("tide", SearchFilters(hasAttachment = true, unread = true))
            advanceUntilIdle()
            assertEquals(
                FeedSectionStatus.Blocked(
                    listOf(FeedSearchPlan.MailOnlyFilter.HAS_ATTACHMENT, FeedSearchPlan.MailOnlyFilter.FOLDER_ONLY),
                ),
                model.state.value.feedStatus,
            )

            model.clearMailOnlyFilters()
            advanceUntilIdle()

            assertEquals(
                listOf(
                    Request("tide", SearchFilters(hasAttachment = true, unread = true), folder = "Archive"),
                    Request("tide", SearchFilters(unread = true)),
                ),
                mail.requests,
            )
            assertEquals(listOf("a1"), model.feedRows)
            assertEquals(SearchFilters(unread = true), model.state.value.filters)
            assertFalse(model.state.value.folderOnly)
        }

    @Test
    fun `only in this folder goes to the server as the folder, and needs a folder to mean anything`() =
        runTest(dispatcher) {
            seedFeed(article(1))
            val over = model(SearchMedium.ALL, folder = "Archive")
            over.setFolderOnly(true)
            over.submit("tide")
            advanceUntilIdle()
            assertEquals(Request("tide", folder = "Archive"), mail.requests.last())
            assertTrue(over.state.value.searchedFolderOnly)

            // Opened from the folder list there is no folder: the switch is not offered, and means nothing.
            val hub = model(SearchMedium.ALL, folder = null)
            hub.setFolderOnly(true)
            hub.submit("tide")
            advanceUntilIdle()
            assertEquals(Request("tide"), mail.requests.last())
            assertEquals(listOf("a1"), hub.feedRows)
        }

    @Test
    fun `filters alone are a search of both halves with no term`() =
        runTest(dispatcher) {
            seedFeed(article(1, isRead = true), article(2))
            val model = model(SearchMedium.ALL)
            model.submit("", SearchFilters(unread = true))
            advanceUntilIdle()

            assertEquals(listOf(Request(null, SearchFilters(unread = true))), mail.requests)
            assertEquals(listOf("a2"), model.feedRows)
        }

    @Test
    fun `with nothing asked the feed half lists nothing`() =
        runTest(dispatcher) {
            seedFeed(article(1))
            val model = model(SearchMedium.ALL)
            model.submit("  ")
            advanceUntilIdle()

            assertEquals(FeedSectionStatus.NotAsked, model.state.value.feedStatus)
            assertEquals(0, store.searches.size)
            // Mail runs as it always has.
            assertEquals(listOf(Request(null)), mail.requests)
        }

    @Test
    fun `a date that is no date stops the search before either half runs`() =
        runTest(dispatcher) {
            seedFeed(article(1))
            val model = model(SearchMedium.ALL)
            model.submit("tide", SearchFilters(since = "last week"))
            advanceUntilIdle()

            assertEquals("Dates must be YYYY-MM-DD", model.state.value.error)
            assertNull(model.state.value.submitted)
            assertEquals(0, mail.requests.size)
            assertEquals(0, store.searches.size)

            // A date field left holding spaces is not a date at all.
            model.submit("tide", SearchFilters(since = "  "))
            advanceUntilIdle()
            assertNull(model.state.value.error)
            assertEquals(listOf(Request("tide")), mail.requests)
        }

    // ------------------------------------------------- when mail cannot be had

    @Test
    fun `a failed mail search leaves the feed results, and Retry asks again`() =
        runTest(dispatcher) {
            seedFeed(article(1))
            mail.answer = { throw IOException("no route") }

            val model = model(SearchMedium.ALL)
            model.submit("tide")
            advanceUntilIdle()

            assertTrue(model.state.value.mailStatus is MailSectionStatus.Failed)
            assertEquals(listOf("a1"), model.feedRows)
            assertFalse(SearchSections.nothingMatched(model.state.value.mailStatus, model.state.value.feedStatus))

            // A pick does not ask by itself for what just failed.
            model.pick(SearchMedium.MAIL)
            advanceUntilIdle()
            assertEquals(1, mail.requests.size)

            mail.answer = { page(first = 5, count = 1) }
            model.retryMail()
            advanceUntilIdle()
            assertEquals(2, mail.requests.size)
            assertEquals(listOf(5L), model.mailRows)
            assertNull(model.state.value.mailFailure)
        }

    @Test
    fun `under Feeds neither Retry nor a failed write elsewhere sends anything`() =
        runTest(dispatcher) {
            seedFeed(article(1))
            val model = model(SearchMedium.FEEDS)
            model.submit("tide")
            advanceUntilIdle()

            model.retryMail()
            model.retryMailPage()
            model.loadMore()
            mailEvents.emit(MailEvent.Reconcile("INBOX"))
            advanceUntilIdle()

            assertEquals(0, mail.requests.size)
        }

    @Test
    fun `under Feeds a mail half loaded earlier is not paged, retried or re-asked`() =
        runTest(dispatcher) {
            seedFeed(article(1))
            mail.answer = { page(first = 10, count = 2, total = 9, next = "c1") }
            val model = model(SearchMedium.ALL)
            model.submit("tide")
            advanceUntilIdle()
            model.pick(SearchMedium.FEEDS)
            advanceUntilIdle()

            // The mail half holds rows and a next page; none of it is Feeds' to ask for.
            model.loadMore()
            model.retryMail()
            model.retryMailPage()
            advanceUntilIdle()

            assertEquals(1, mail.requests.size)
            assertEquals(listOf(10L, 9L), model.mailRows)
        }

    @Test
    fun `when neither half matches there is one empty state for both`() =
        runTest(dispatcher) {
            seedFeed(article(1))
            val model = model(SearchMedium.ALL)
            model.submit("lighthouse")
            advanceUntilIdle()

            assertEquals(MailSectionStatus.Empty, model.state.value.mailStatus)
            assertEquals(FeedSectionStatus.Empty, model.state.value.feedStatus)
            assertTrue(SearchSections.nothingMatched(model.state.value.mailStatus, model.state.value.feedStatus))
        }

    @Test
    fun `a reply to a search that has been replaced is dropped`() =
        runTest(dispatcher) {
            val first = CompletableDeferred<SearchResult>()
            mail.answer = { request -> if (request.text == "tide") first.await() else page(first = 2, count = 1) }

            val model = model(SearchMedium.MAIL)
            model.submit("tide")
            advanceUntilIdle()
            model.submit("harbour")
            advanceUntilIdle()
            first.complete(page(first = 99, count = 3))
            advanceUntilIdle()

            assertEquals(listOf(2L), model.mailRows)
            assertEquals(1, model.state.value.mailTotal)
        }

    @Test
    fun `a new search under Feeds still drops the mail reply the old one was waiting for`() =
        runTest(dispatcher) {
            seedFeed(article(1))
            val old = CompletableDeferred<SearchResult>()
            mail.answer = { request -> if (request.text == "tide") old.await() else page(first = 2, count = 1) }

            val model = model(SearchMedium.ALL)
            model.submit("tide")
            advanceUntilIdle()
            model.pick(SearchMedium.FEEDS)
            // Under Feeds the new search sends nothing, so nothing else replaces the request in flight.
            model.submit("harbour")
            advanceUntilIdle()
            old.complete(page(first = 99, count = 3))
            advanceUntilIdle()

            assertEquals(emptyList<Long>(), model.mailRows, "rows of the search before this one")
            assertEquals(listOf(Request("tide")), mail.requests)

            model.pick(SearchMedium.ALL)
            advanceUntilIdle()
            assertEquals(Request("harbour"), mail.requests.last())
            assertEquals(listOf(2L), model.mailRows)
        }

    @Test
    fun `a search asked again from its first page drops the next page still in flight`() =
        runTest(dispatcher) {
            val second = CompletableDeferred<SearchResult>()
            var firstPages = 0
            mail.answer = { request ->
                if (request.cursor != null) {
                    second.await()
                } else {
                    firstPages++
                    if (firstPages ==
                        1
                    ) {
                        page(first = 10, count = 2, total = 4, next = "c1")
                    } else {
                        page(first = 20, count = 2)
                    }
                }
            }
            val model = model(SearchMedium.MAIL)
            model.submit("tide")
            advanceUntilIdle()
            model.loadMore()
            advanceUntilIdle()

            // A write in INBOX fails somewhere: the search is read again from the top.
            mailEvents.emit(MailEvent.Reconcile("INBOX"))
            advanceUntilIdle()
            second.complete(page(first = 8, count = 2))
            advanceUntilIdle()

            assertEquals(listOf(20L, 19L), model.mailRows, "the old second page is not added to the fresh first one")
            assertNull(model.state.value.cursor)
        }

    @Test
    fun `a read of the device for a search that has been replaced is dropped`() =
        runTest(dispatcher) {
            seedFeed(article(1), article(2, title = "Harbour news"))
            store.gatedText = "tide"

            val model = model(SearchMedium.FEEDS)
            model.submit("tide")
            advanceUntilIdle()
            model.submit("harbour")
            advanceUntilIdle()
            assertEquals(listOf("a2"), model.feedRows)

            // The first read comes back with its rows after the second has been shown.
            store.gate.complete(Unit)
            advanceUntilIdle()

            assertEquals(listOf("a2"), model.feedRows)
            assertEquals(1, model.state.value.feedCount)
        }

    // ------------------------------------------------------------- paging

    @Test
    fun `mail pages append without repeating a row, and the count stays the first page's`() =
        runTest(dispatcher) {
            mail.answer = { request ->
                when (request.cursor) {
                    null -> page(first = 10, count = 3, total = 5, next = "c1")
                    // The boundary shifted: uid 8 comes again.
                    else -> page(first = 8, count = 3, total = 3)
                }
            }
            val model = model(SearchMedium.MAIL)
            model.submit("tide")
            advanceUntilIdle()
            assertEquals("c1", model.state.value.cursor)

            model.loadMore()
            advanceUntilIdle()

            assertEquals(listOf(Request("tide"), Request("tide", cursor = "c1")), mail.requests)
            assertEquals(listOf(10L, 9L, 8L, 7L, 6L), model.mailRows)
            assertNull(model.state.value.cursor)
            assertEquals(5, model.state.value.mailTotal)

            model.loadMore()
            advanceUntilIdle()
            assertEquals(2, mail.requests.size, "nothing past the last page")
        }

    @Test
    fun `a next page that fails keeps the rows, and its Retry asks for that page`() =
        runTest(dispatcher) {
            mail.answer = { request ->
                if (request.cursor ==
                    null
                ) {
                    page(first = 10, count = 2, total = 4, next = "c1")
                } else {
                    throw IOException("down")
                }
            }
            val model = model(SearchMedium.MAIL)
            model.submit("tide")
            advanceUntilIdle()
            model.loadMore()
            advanceUntilIdle()

            assertEquals(listOf(10L, 9L), model.mailRows)
            assertTrue(model.state.value.mailFailure != null)
            assertTrue(model.state.value.mailStatus is MailSectionStatus.Rows, "rows on screen are not a failed search")

            mail.answer = { page(first = 8, count = 2) }
            model.retryMailPage()
            advanceUntilIdle()
            assertEquals(Request("tide", cursor = "c1"), mail.requests.last())
            assertEquals(listOf(10L, 9L, 8L, 7L), model.mailRows)
        }

    @Test
    fun `the server's cap shows as a count with a plus sign`() =
        runTest(dispatcher) {
            mail.answer = { page(first = 10, count = 2, total = 5000, truncated = true) }
            val model = model(SearchMedium.ALL)
            model.submit("tide")
            advanceUntilIdle()

            val status = model.state.value.mailStatus as MailSectionStatus.Rows
            assertEquals("5000+", SearchSections.countText(status.total, status.truncated))
        }

    @Test
    fun `the article list pages from the device by the last row read`() =
        runTest(dispatcher) {
            seedFeed(*(1..59).map { article(it) }.toTypedArray())
            val model = model(SearchMedium.FEEDS)
            model.submit("tide")
            advanceUntilIdle()

            assertEquals(50, model.feedRows.size)
            assertTrue(model.state.value.feedHasMore)
            assertEquals(59, model.state.value.feedCount)

            model.loadMoreFeed()
            advanceUntilIdle()

            assertEquals((59 downTo 1).map { "a$it" }, model.feedRows)
            assertFalse(model.state.value.feedHasMore)
            val (_, limit, after) = store.searches.last()
            assertEquals(50, limit)
            assertEquals("a10", after?.sortKey?.substringAfter('#'))

            model.loadMoreFeed()
            advanceUntilIdle()
            assertEquals(2, store.searches.size, "nothing past the end")
        }

    @Test
    fun `the list can ask for the next page the moment a page's rows are drawn`() =
        runTest(dispatcher) {
            seedFeed(*(1..59).map { article(it) }.toTypedArray())
            repeat(60) {
                memory.upsertItems(
                    listOf(
                        article(
                            it % 60,
                            feedId = "f2",
                            title = "Tide report ${it + 100}",
                        ).copy(itemId = "b$it", sortKey = "2026-02-01T00:00:00+00:00#b%03d".format(it)),
                    ),
                )
            }
            val model = model(SearchMedium.FEEDS)
            model.submit("tide")
            advanceUntilIdle()
            assertEquals(50, model.feedRows.size)

            // The screen's sentinel asks again as soon as the second page is on
            // screen, which is before that read has finished with its rows.
            store.onPendingRead = { model.loadMoreFeed() }
            model.loadMoreFeed()
            advanceUntilIdle()

            assertEquals(119, model.feedRows.size, "the third page was read too")
            assertEquals(119, model.feedRows.toSet().size)
            assertFalse(model.state.value.feedHasMore)
        }

    @Test
    fun `under All the article section does not page`() =
        runTest(dispatcher) {
            seedFeed(*(1..59).map { article(it) }.toTypedArray())
            val model = model(SearchMedium.ALL)
            model.submit("tide")
            advanceUntilIdle()
            model.loadMoreFeed()
            advanceUntilIdle()

            assertEquals(1, store.searches.size)
            assertEquals(5, (model.state.value.feedStatus as FeedSectionStatus.Rows).shown.size)
            assertEquals(59, (model.state.value.feedStatus as FeedSectionStatus.Rows).total)
        }

    // ------------------------------------------------------- a message's row

    @Test
    fun `a message's flags are written in its own folder and shown at once`() =
        runTest(dispatcher) {
            mail.answer =
                { SearchResult(envelopes = listOf(message(4, "Archive"), message(4, "INBOX")), totalEstimate = 2) }
            val model = model(SearchMedium.ALL)
            model.submit("tide")
            advanceUntilIdle()
            val archived =
                model.state.value.results
                    .first()

            model.toggleSeen(archived)
            model.toggleDefaultFlag(archived)
            assertEquals(
                listOf("\\Seen", builtIn),
                model.state.value.results
                    .first()
                    .flags,
                "before the server answers",
            )
            assertEquals(
                emptyList<String>(),
                model.state.value.results[1]
                    .flags,
                "its namesake in INBOX is another message",
            )
            advanceUntilIdle()

            assertEquals(
                listOf(FlagWrite("Archive", 4, "\\Seen", true), FlagWrite("Archive", 4, builtIn, true)),
                mail.flagWrites,
            )

            model.setFlagOn(
                model.state.value.results
                    .first(),
                builtIn,
                false,
            )
            advanceUntilIdle()
            assertEquals(
                listOf("\\Seen"),
                model.state.value.results
                    .first()
                    .flags,
            )
        }

    @Test
    fun `a dispose resolves against the row's own folder`() =
        runTest(dispatcher) {
            mail.answer = {
                SearchResult(
                    envelopes = listOf(message(1, "INBOX"), message(2, "Archive"), message(3, "Trash")),
                    totalEstimate = 3,
                )
            }
            val model = model(SearchMedium.MAIL)
            model.submit("tide")
            advanceUntilIdle()
            val rows = model.state.value.results

            rows.forEach(model::dispose)
            advanceUntilIdle()

            assertEquals(
                listOf(Move("INBOX", 1, "Archive", markSeen = false), Move("Archive", 2, "INBOX", markSeen = false)),
                mail.moves.map { it.copy(markSeen = false) },
            )
            assertEquals(listOf("Trash" to 3L), mail.purges)
            assertEquals(emptyList<Long>(), model.mailRows)

            preferences.value = AppPreferences(disposeAction = DisposeAction.TRASH)
            mail.answer = { SearchResult(envelopes = listOf(message(7, "INBOX")), totalEstimate = 1) }
            model.submit("tide")
            advanceUntilIdle()
            model.dispose(
                model.state.value.results
                    .single(),
            )
            advanceUntilIdle()
            assertEquals("Trash", mail.moves.last().destination)
        }

    @Test
    fun `the Mail section's count follows a message moved out of its rows`() =
        runTest(dispatcher) {
            mail.answer = { page(first = 20, count = 8, total = 293) }
            val model = model(SearchMedium.ALL)
            model.submit("tide")
            advanceUntilIdle()

            model.dispose(
                model.state.value.results
                    .first(),
            )
            advanceUntilIdle()

            val status = model.state.value.mailStatus as MailSectionStatus.Rows
            assertEquals(292, status.total)
            assertEquals(listOf(19L, 18L, 17L, 16L, 15L), status.shown.map { it.id }, "the sixth match moves up")

            // The reader, or the folder's own list, moves another one.
            mailEvents.emit(MailEvent.Removed("INBOX", setOf(19, 404), "Archive"))
            advanceUntilIdle()
            assertEquals(291, (model.state.value.mailStatus as MailSectionStatus.Rows).total, "one row went, not two")
        }

    @Test
    fun `the count never falls below the rows on screen`() =
        runTest(dispatcher) {
            // The server's figure can trail a page it has just served.
            mail.answer = { page(first = 5, count = 3, total = 1) }
            val model = model(SearchMedium.ALL)
            model.submit("tide")
            advanceUntilIdle()
            assertEquals(3, (model.state.value.mailStatus as MailSectionStatus.Rows).total)

            model.dispose(
                model.state.value.results
                    .first(),
            )
            advanceUntilIdle()
            assertEquals(2, (model.state.value.mailStatus as MailSectionStatus.Rows).total)
        }

    @Test
    fun `a second dispose of a message already leaving is dropped`() =
        runTest(dispatcher) {
            mail.answer = { page(first = 5, count = 2, total = 2) }
            mail.writeGate = CompletableDeferred()
            val model = model(SearchMedium.MAIL)
            model.submit("tide")
            advanceUntilIdle()
            val row =
                model.state.value.results
                    .first()

            model.dispose(row)
            model.dispose(row)
            advanceUntilIdle()
            assertEquals(1, mail.moves.size)

            mail.writeGate?.complete(Unit)
            advanceUntilIdle()
            assertEquals(1, model.state.value.mailTotal)
        }

    @Test
    fun `a write that fails says so and asks the server what is true`() =
        runTest(dispatcher) {
            mail.answer = { page(first = 5, count = 2, total = 2) }
            mail.writeFailure = IOException("down")
            val model = model(SearchMedium.MAIL)
            model.submit("tide")
            advanceUntilIdle()

            model.dispose(
                model.state.value.results
                    .first(),
            )
            advanceUntilIdle()

            assertTrue(model.state.value.error != null)
            assertEquals(2, mail.requests.size, "the search again, from its first page")
            assertEquals(listOf(5L, 4L), model.mailRows, "the message is still where it was")
            assertEquals(2, model.state.value.mailTotal)

            model.toggleSeen(
                model.state.value.results
                    .first(),
            )
            advanceUntilIdle()
            assertEquals(3, mail.requests.size)
            assertFalse(
                model.state.value.results
                    .first()
                    .isSeen,
            )

            model.dismissError()
            assertNull(model.state.value.error)
        }

    @Test
    fun `changes made in a reader reach the results`() =
        runTest(dispatcher) {
            mail.answer =
                { SearchResult(envelopes = listOf(message(4, "Archive"), message(4, "INBOX")), totalEstimate = 2) }
            val model = model(SearchMedium.MAIL)
            model.submit("tide")
            advanceUntilIdle()

            mailEvents.emit(MailEvent.FlagChanged("INBOX", setOf(4), later, true))
            advanceUntilIdle()
            assertEquals(
                listOf(emptyList(), listOf(later)),
                model.state.value.results
                    .map { it.flags },
            )

            mailEvents.emit(MailEvent.FlagChanged("INBOX", setOf(4), later, false))
            mailEvents.emit(MailEvent.Removed("Archive", setOf(4), "Trash"))
            advanceUntilIdle()
            assertEquals(
                listOf("INBOX"),
                model.state.value.results
                    .map { it.folder },
            )
            assertEquals(
                emptyList<String>(),
                model.state.value.results
                    .single()
                    .flags,
            )
        }

    @Test
    fun `a failed write elsewhere re-asks only a search it could have touched`() =
        runTest(dispatcher) {
            mail.answer =
                { SearchResult(envelopes = listOf(message(4, "Archive"), message(5, "INBOX")), totalEstimate = 2) }
            val model = model(SearchMedium.MAIL)
            model.submit("tide")
            advanceUntilIdle()

            mailEvents.emit(MailEvent.Reconcile("Sent"))
            advanceUntilIdle()
            assertEquals(1, mail.requests.size, "no result is in Sent")

            mailEvents.emit(MailEvent.Reconcile("Archive"))
            advanceUntilIdle()
            assertEquals(2, mail.requests.size)

            // A row that left INBOX, then the move failing: the results are owed a fresh read.
            mailEvents.emit(MailEvent.Removed("INBOX", setOf(5), "Archive"))
            advanceUntilIdle()
            assertEquals(listOf(4L), model.mailRows)
            mailEvents.emit(MailEvent.Reconcile("INBOX"))
            advanceUntilIdle()
            assertEquals(3, mail.requests.size)
            assertEquals(listOf(4L, 5L), model.mailRows)
        }

    @Test
    fun `under Feeds a failed write marks the mail half stale, and the next pick asks again`() =
        runTest(dispatcher) {
            mail.answer = { page(first = 5, count = 2, total = 2) }
            val model = model(SearchMedium.ALL)
            model.submit("tide")
            advanceUntilIdle()
            model.pick(SearchMedium.FEEDS)
            advanceUntilIdle()

            mailEvents.emit(MailEvent.Reconcile("INBOX"))
            advanceUntilIdle()
            assertEquals(1, mail.requests.size, "nothing is sent under Feeds")

            model.pick(SearchMedium.ALL)
            advanceUntilIdle()
            assertEquals(2, mail.requests.size)
        }

    // ------------------------------------------------------- an article's row

    @Test
    fun `an article's read mark is written through the feed engine and queued`() =
        runTest(dispatcher) {
            seedFeed(article(1), article(2))
            val model = model(SearchMedium.FEEDS)
            model.submit("tide")
            advanceUntilIdle()
            val row =
                model.state.value.feed
                    .first()

            model.setRead(row, true)
            assertTrue(
                model.state.value.feed
                    .first()
                    .isRead,
                "shown at once",
            )
            advanceUntilIdle()

            assertTrue(memory.item("f1", row.sortKey)!!.isRead)
            assertEquals(1, feedClient.stateCalls.flatten().size)
            assertEquals(0, mail.requests.size)
        }

    @Test
    fun `an article that stops matching stays until the half is next read`() =
        runTest(dispatcher) {
            seedFeed(article(1), article(2))
            val model = model(SearchMedium.FEEDS)
            model.submit("tide", SearchFilters(unread = true))
            advanceUntilIdle()
            assertEquals(listOf("a2", "a1"), model.feedRows)

            model.setRead(
                model.state.value.feed
                    .first(),
                true,
            )
            advanceUntilIdle()
            assertEquals(listOf("a2", "a1"), model.feedRows, "the row does not jump out from under a finger")

            feedEvents.post(FeedEvent.Changed)
            advanceUntilIdle()
            assertEquals(listOf("a1"), model.feedRows)
            assertEquals(1, model.state.value.feedCount)
        }

    @Test
    fun `an article's flags are set by slot, the built-in flag as its favorite mark`() =
        runTest(dispatcher) {
            seedFeed(article(1))
            val model = model(SearchMedium.FEEDS)
            model.submit("tide")
            advanceUntilIdle()
            val row =
                model.state.value.feed
                    .single()

            model.setFeedFlag(row, builtIn, true)
            model.setFeedFlag(row, later, true)
            advanceUntilIdle()

            val shown =
                model.state.value.feed
                    .single()
            assertTrue(shown.isFavorite)
            assertEquals(setOf(later), shown.flags)
            assertTrue(memory.item("f1", row.sortKey)!!.isFavorite)
        }

    @Test
    fun `opening an article marks it read only when the feed reader's preference says so`() =
        runTest(dispatcher) {
            seedFeed(article(1))
            val model = model(SearchMedium.FEEDS)
            model.submit("tide")
            advanceUntilIdle()

            preferences.value = AppPreferences(rssMarkAsRead = MarkAsRead.MANUAL)
            model.didOpen(
                model.state.value.feed
                    .single(),
            )
            advanceUntilIdle()
            assertFalse(
                model.state.value.feed
                    .single()
                    .isRead,
            )

            preferences.value = AppPreferences(rssMarkAsRead = MarkAsRead.ON_OPEN)
            model.didOpen(
                model.state.value.feed
                    .single(),
            )
            advanceUntilIdle()
            assertTrue(
                model.state.value.feed
                    .single()
                    .isRead,
            )
        }

    @Test
    fun `a change made in the feed reader reaches its row, and a sync re-reads as deep as is loaded`() =
        runTest(dispatcher) {
            seedFeed(*(1..59).map { article(it) }.toTypedArray())
            val model = model(SearchMedium.FEEDS)
            model.submit("tide")
            advanceUntilIdle()
            model.loadMoreFeed()
            advanceUntilIdle()
            assertEquals(59, model.feedRows.size)

            feedEvents.post(
                FeedEvent.ItemChanged(
                    model.state.value.feed
                        .first()
                        .copy(isRead = true, isFavorite = true),
                ),
            )
            advanceUntilIdle()
            assertTrue(
                model.state.value.feed
                    .first()
                    .isRead,
            )
            assertTrue(
                model.state.value.feed
                    .first()
                    .isFavorite,
            )

            memory.upsertItems(listOf(article(60)))
            feedEvents.post(FeedEvent.Changed)
            advanceUntilIdle()
            assertEquals(59, store.searches.last().second, "as many rows as were on screen")
            assertEquals("a60", model.feedRows.first())
            assertTrue(model.state.value.feedHasMore)
            assertEquals(60, model.state.value.feedCount)
        }
}
