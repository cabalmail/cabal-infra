package com.cabalmail.kit.rss

import com.cabalmail.kit.models.RssItem
import com.cabalmail.kit.models.RssSubscription
import com.cabalmail.kit.settings.FlagCriterion
import com.cabalmail.kit.settings.FlagPalette
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import java.sql.Connection

/**
 * The search of every feed at once (`docs/1.x/post-wave-3/android-parity.md`,
 * leg L7): which cached items an [RssItemSearch] finds and in what order,
 * as [InMemoryRssStore] answers it and as the SQL [RoomRssStore] runs
 * answers it on real SQLite built from the exported schema. Both are asked
 * the same questions over the same rows and held to the same answers.
 *
 * What this does not run is Room itself: the statement is run through JDBC
 * as [RssSearchQuery] builds it.
 */
class RssItemSearchTest {
    private val later = "cabal-flag-01"

    private fun item(
        feedId: String,
        id: String,
        at: String,
        title: String,
        body: String = "",
        isRead: Boolean = false,
        isReadExplicit: Boolean = true,
        isFavorite: Boolean = false,
        flags: Set<String> = emptySet(),
    ) = RssItem(
        feedId = feedId,
        sortKey = "$at#$id",
        itemId = id,
        title = title,
        publishedAt = at,
        summaryHtml = "<p>$body</p>",
        isRead = isRead,
        isReadExplicit = isReadExplicit,
        isFavorite = isFavorite,
        flags = flags,
    )

    /** `s1` follows `f1` with a watermark on 3 January; `s2` follows `f2`; nobody follows `f3`. */
    private val subscriptions =
        listOf(
            RssSubscription(subscriptionId = "s1", feedId = "f1", readWatermark = "2026-01-03T00:00:00+00:00"),
            RssSubscription(subscriptionId = "s2", feedId = "f2"),
        )

    private val items =
        listOf(
            item("f1", "a", "2026-01-05T10:00:00+00:00", "Lighthouse keepers", "a storm at sea"),
            item("f2", "b", "2026-01-04T10:00:00+00:00", "Harbour news", "the lighthouse was repainted", isRead = true),
            // No mark of the user's own: read because it is older than the feed's watermark.
            item("f1", "c", "2026-01-02T10:00:00+00:00", "Lighthouse history", "old", isReadExplicit = false),
            item("f2", "d", "2026-01-06T10:00:00+00:00", "Tide tables", "light winds", isFavorite = true),
            item("f3", "e", "2026-01-07T10:00:00+00:00", "Lighthouse for sale", "a feed nobody follows"),
            item("f1", "f", "", "Lighthouse undated", "no date at all", flags = setOf(later)),
            // The same sort key as f1's `a`, in another feed.
            item("f2", "a", "2026-01-05T10:00:00+00:00", "Lighthouses of the north", "a second feed"),
            item(
                "f1",
                "h",
                "2026-01-06T23:30:00+00:00",
                "Night lighthouse",
                "late",
                isFavorite = true,
                flags = setOf(later),
            ),
        )

    private val everyLighthouse = listOf("f1/h", "f2/a", "f1/a", "f2/b", "f1/c", "f1/f")

    private val cases: List<Pair<RssItemSearch, List<String>>> =
        listOf(
            // Every subscribed feed, newest first; the unfollowed feed's item is not found.
            RssItemSearch(text = "lighthouse") to everyLighthouse,
            // Each word is a prefix, in the title or the body.
            RssItemSearch(text = "lighth") to everyLighthouse,
            RssItemSearch(text = "keep") to listOf("f1/a"),
            RssItemSearch(text = "repaint") to listOf("f2/b"),
            RssItemSearch(text = "light") to listOf("f1/h", "f2/d", "f2/a", "f1/a", "f2/b", "f1/c", "f1/f"),
            // Every word is required, in any order.
            RssItemSearch(text = "storm lighthouse") to listOf("f1/a"),
            RssItemSearch(text = "lighthouse tide") to emptyList(),
            // Case and punctuation are not part of a word; an operator word is a word.
            RssItemSearch(text = "  LIGHTHOUSE!! keep* ") to listOf("f1/a"),
            RssItemSearch(text = "lighthouse OR tide") to emptyList(),
            RssItemSearch(text = "\"") to emptyList(),
            // Nothing to match on finds nothing, not everything.
            RssItemSearch() to emptyList(),
            RssItemSearch(text = "!!") to emptyList(),
            // Unread by the store's rule: an explicit mark, else the feed's watermark.
            RssItemSearch(unread = true) to listOf("f1/h", "f2/d", "f2/a", "f1/a", "f1/f"),
            RssItemSearch(text = "lighth", unread = true) to listOf("f1/h", "f2/a", "f1/a", "f1/f"),
            // A flag by the criterion a list's pill uses.
            RssItemSearch(flag = FlagCriterion.Slot(later)) to listOf("f1/h", "f1/f"),
            RssItemSearch(flag = FlagCriterion.Slot(FlagPalette.SYSTEM_SLOT)) to listOf("f1/h", "f2/d"),
            RssItemSearch(flag = FlagCriterion.AnyFlag) to listOf("f1/h", "f2/d", "f1/f"),
            RssItemSearch(text = "tide", flag = FlagCriterion.AnyFlag) to listOf("f2/d"),
            RssItemSearch(text = "lighth", flag = FlagCriterion.Slot("%")) to emptyList(),
            // Since includes its day, Before does not, and an item with no date is on no day.
            RssItemSearch(since = "2026-01-05") to listOf("f1/h", "f2/d", "f2/a", "f1/a"),
            RssItemSearch(before = "2026-01-05") to listOf("f2/b", "f1/c"),
            RssItemSearch(since = "2026-01-04", before = "2026-01-06") to listOf("f2/a", "f1/a", "f2/b"),
            // 23:30 on the 6th is the 6th: the day is the one the stored instant leads with.
            RssItemSearch(text = "night", since = "2026-01-07") to emptyList(),
            RssItemSearch(text = "night", before = "2026-01-07") to listOf("f1/h"),
            RssItemSearch(text = "lighth", since = "2026-01-01") to listOf("f1/h", "f2/a", "f1/a", "f2/b", "f1/c"),
            RssItemSearch(text = "lighth", unread = true, since = "2026-01-06") to listOf("f1/h"),
        )

    // ------------------------------------------------------------ in memory

    private suspend fun store() =
        InMemoryRssStore().also { store ->
            subscriptions.forEach { store.upsertSubscription(it) }
            store.upsertItems(items)
        }

    private fun List<RssItem>.ids() = map { "${it.feedId}/${it.itemId}" }

    @Test
    fun `the in-memory store finds each search's items, newest first`() =
        runTest {
            val store = store()
            for ((search, expected) in cases) {
                assertEquals(expected, store.searchItems(search, limit = 100).ids(), "$search")
                assertEquals(expected.size, store.searchItemCount(search), "the count of $search")
            }
        }

    @Test
    fun `an item is found as its list shows it, read state computed and its subscription named`() =
        runTest {
            val found =
                store()
                    .searchItems(
                        RssItemSearch(text = "lighth"),
                        limit = 100,
                    ).associateBy { "${it.feedId}/${it.itemId}" }

            assertTrue(found.getValue("f1/c").isRead, "older than the watermark")
            assertFalse(found.getValue("f1/a").isRead)
            assertTrue(found.getValue("f2/b").isRead)
            assertEquals("s1", found.getValue("f1/a").subscriptionId)
            assertEquals("s2", found.getValue("f2/a").subscriptionId)
            assertEquals(setOf(later), found.getValue("f1/h").flags)
        }

    @Test
    fun `pages neither skip a row nor repeat one`() =
        runTest {
            val store = store()
            val search = RssItemSearch(text = "lighth")

            val pages = mutableListOf<List<RssItem>>()
            var after: RssItemCursor? = null
            do {
                val page = store.searchItems(search, limit = 2, after = after)
                if (page.isNotEmpty()) {
                    pages += page
                    after = RssItemCursor.after(page.last())
                }
            } while (page.size == 2)

            assertEquals(listOf(2, 2, 2), pages.map { it.size })
            assertEquals(everyLighthouse, pages.flatten().ids())
            assertEquals(
                emptyList<String>(),
                store.searchItems(search, limit = 2, after = after).ids(),
                "nothing past the end",
            )
        }

    @Test
    fun `a mark made between two pages moves no row across the boundary`() =
        runTest {
            val store = store()
            val search = RssItemSearch(text = "lighth", unread = true)

            val first = store.searchItems(search, limit = 2)
            assertEquals(listOf("f1/h", "f2/a"), first.ids())
            // The first row is read now and leaves the search. An offset of
            // two would then start past `f1/a`.
            store.setRead("f1", first.first().sortKey, true)

            val second = store.searchItems(search, limit = 2, after = RssItemCursor.after(first.last()))
            assertEquals(listOf("f1/a", "f1/f"), second.ids())
        }

    @Test
    fun `an unsubscribed feed's items are found by nothing, and with no subscription nothing is`() =
        runTest {
            val store = store()

            assertEquals(emptyList<String>(), store.searchItems(RssItemSearch(text = "sale")).ids())
            assertEquals(0, store.searchItemCount(RssItemSearch(text = "sale")))

            val empty = InMemoryRssStore().also { it.upsertItems(items) }
            assertEquals(emptyList<String>(), empty.searchItems(RssItemSearch(text = "lighth")).ids())
            assertEquals(0, empty.searchItemCount(RssItemSearch(text = "lighth")))
        }

    // ------------------------------------------------------------- real SQLite

    private val feedIds = subscriptions.map { it.feedId }.sorted()

    /** The exported schema as Room creates it, holding the same subscriptions and items. */
    private fun database(): Connection =
        ExportedSchema.created(RssDatabase.VERSION).also { database ->
            for (subscription in subscriptions) {
                database.run(
                    "INSERT INTO rss_subscriptions (subscription_id, feed_id, folder_id, custom_title, " +
                        "ordering_mode, default_open_mode, default_styling, default_remote_content, " +
                        "default_filter, notifications_enabled, credentials_scheme, read_watermark, " +
                        "data_store_uuid, created_at, feed_json) VALUES (?, ?, '', '', 'newest_first', " +
                        "'summary', 'reader', 'inherit', 'unread', 0, '', ?, '', '', '')",
                    subscription.subscriptionId,
                    subscription.feedId,
                    subscription.readWatermark,
                )
            }
            for (item in items) {
                // The columns the store writes for an item; the index's
                // rows are written by the triggers Room declares.
                database.run(
                    "INSERT INTO rss_items (feed_id, sort_key, item_id, guid, title, author, url, published_at, " +
                        "updated_at, fetched_at, fetched_key, summary_html, content_html, body_text, is_read, " +
                        "is_favorite, state_is_explicit, cached_at, flags) " +
                        "VALUES (?, ?, ?, '', ?, '', '', ?, '', '', '', ?, '', ?, ?, ?, ?, '', ?)",
                    item.feedId,
                    item.sortKey,
                    item.itemId,
                    item.title,
                    item.publishedAt,
                    item.summaryHtml,
                    RssRules.bodyText(item.bodyHtml),
                    if (item.isRead) 1 else 0,
                    if (item.isFavorite) 1 else 0,
                    if (item.isReadExplicit) 1 else 0,
                    RssStoredFlags.encode(item.flags),
                )
            }
        }

    /** A statement's rows, each as its columns by name. */
    private fun Connection.named(statement: RssSearchQuery.Statement): List<Map<String, String?>> =
        prepareStatement(statement.sql).use { prepared ->
            statement.binds.forEachIndexed { index, value -> prepared.setObject(index + 1, value) }
            prepared.executeQuery().use { result ->
                val labels = (1..result.metaData.columnCount).map { result.metaData.getColumnLabel(it) }
                buildList {
                    while (result.next()) add(labels.associateWith { result.getString(it) })
                }
            }
        }

    /** `feed/item` of each row a page statement returns. */
    private fun Connection.page(
        search: RssItemSearch,
        limit: Int = 100,
        after: RssItemCursor? = null,
        feeds: List<String> = feedIds,
    ): List<String> {
        val statement = RssSearchQuery.page(search, feeds, limit, after) ?: return emptyList()
        return named(statement).map { "${it["feed_id"]}/${it["item_id"]}" }
    }

    private fun Connection.count(
        search: RssItemSearch,
        feeds: List<String> = feedIds,
    ): Int {
        val statement = RssSearchQuery.count(search, feeds) ?: return 0
        return rows(statement.sql, *statement.binds.toTypedArray())
            .single()
            .single()!!
            .toInt()
    }

    @Test
    fun `the SQL finds the same items in the same order on real SQLite`() {
        val database = database()
        for ((search, expected) in cases) {
            assertEquals(expected, database.page(search), "$search")
            assertEquals(expected.size, database.count(search), "the count of $search")
        }
    }

    @Test
    fun `the SQL reads an item's state as its list reads it`() {
        val statement = RssSearchQuery.page(RssItemSearch(text = "lighth"), feedIds, 100)!!
        val byId = database().named(statement).associateBy { "${it["feed_id"]}/${it["item_id"]}" }

        assertEquals("1", byId.getValue("f1/c")["effective_read"], "older than the watermark")
        assertEquals("0", byId.getValue("f1/a")["effective_read"])
        assertEquals("1", byId.getValue("f2/b")["effective_read"])
        assertEquals("s1", byId.getValue("f1/a")["subscription_id"])
        assertEquals("s2", byId.getValue("f2/a")["subscription_id"])
        assertEquals("""["cabal-flag-01"]""", byId.getValue("f1/h")["flags"])
    }

    @Test
    fun `the SQL's pages neither skip a row nor repeat one`() {
        val database = database()
        val search = RssItemSearch(text = "lighth")

        val pages = mutableListOf<List<String>>()
        var after: RssItemCursor? = null
        do {
            val page = database.page(search, limit = 2, after = after)
            if (page.isNotEmpty()) {
                pages += listOf(page)
                after = cursor(page.last())
            }
        } while (page.size == 2)

        assertEquals(listOf(2, 2, 2), pages.map { it.size })
        assertEquals(everyLighthouse, pages.flatten())
        assertEquals(emptyList<String>(), database.page(search, limit = 2, after = after), "nothing past the end")
    }

    @Test
    fun `on real SQLite a mark made between two pages moves no row across the boundary`() {
        val database = database()
        val search = RssItemSearch(text = "lighth", unread = true)

        val first = database.page(search, limit = 2)
        assertEquals(listOf("f1/h", "f2/a"), first)
        database.run("UPDATE rss_items SET is_read = 1, state_is_explicit = 1 WHERE feed_id = 'f1' AND item_id = 'h'")

        assertEquals(listOf("f1/a", "f1/f"), database.page(search, limit = 2, after = cursor(first.last())))
    }

    /** The cursor after the row `feed/item` names. */
    private fun cursor(id: String): RssItemCursor =
        RssItemCursor.after(items.single { "${it.feedId}/${it.itemId}" == id })

    @Test
    fun `only the feeds it is given are read, and with none there is no statement`() {
        val database = database()

        assertEquals(
            listOf("f1/h", "f1/a", "f1/c", "f1/f"),
            database.page(RssItemSearch(text = "lighth"), feeds = listOf("f1")),
        )
        assertEquals(listOf("f3/e"), database.page(RssItemSearch(text = "sale"), feeds = listOf("f3")))
        assertNull(RssSearchQuery.page(RssItemSearch(text = "lighth"), emptyList()))
        assertNull(RssSearchQuery.count(RssItemSearch(text = "lighth"), emptyList()))
    }

    @Test
    fun `nothing to match on, or a flag no item can carry, has no statement`() {
        assertNull(RssSearchQuery.page(RssItemSearch(), feedIds))
        assertNull(RssSearchQuery.count(RssItemSearch(text = "?!"), feedIds))
        assertNull(RssSearchQuery.page(RssItemSearch(text = "lighth", flag = FlagCriterion.Slot("%")), feedIds))
        assertFalse(RssItemSearch().hasPredicate)
        assertFalse(RssItemSearch(text = " - ").hasPredicate)
        assertTrue(RssItemSearch(unread = true).hasPredicate)
        assertTrue(RssItemSearch(before = "2026-01-01").hasPredicate)
    }

    @Test
    fun `the index is joined only when there are words to look for`() {
        val filtersOnly = RssSearchQuery.page(RssItemSearch(unread = true), feedIds)!!
        val words = RssSearchQuery.page(RssItemSearch(text = "tide"), feedIds)!!

        assertFalse("rss_items_fts" in filtersOnly.sql)
        assertTrue("rss_items_fts MATCH ?" in words.sql)
        // What was typed is bound, never spliced into the statement.
        assertFalse("tide" in words.sql)
        assertEquals(listOf<Any>("tide*", "f1", "f2", RssSearchQuery.PAGE_SIZE), words.binds)
    }
}
