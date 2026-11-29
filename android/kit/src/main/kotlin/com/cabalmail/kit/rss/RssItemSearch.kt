package com.cabalmail.kit.rss

import com.cabalmail.kit.models.RssItem
import com.cabalmail.kit.settings.FlagCriterion

/**
 * What a search of every feed at once asks of the cached items: the feed
 * half of the app's search (`docs/1.x/post-wave-3/android-parity.md`, leg
 * L7), the Kotlin sibling of the Apple kit's `RssStore.ItemSearch`.
 *
 * The text is matched as the per-feed search matches it: every word a
 * prefix, all of them required, in the title or the body. The rest narrows
 * as the mail search's filters of the same names do: unread by the store's
 * read rule, a flag by the criterion a list's pill uses, and the two dates
 * by the day (UTC) an item was published, [since] included and [before]
 * not.
 */
data class RssItemSearch(
    val text: String = "",
    val unread: Boolean = false,
    val flag: FlagCriterion? = null,
    /** A day, `YYYY-MM-DD`: items published on it or later. */
    val since: String? = null,
    /** A day, `YYYY-MM-DD`: items published before it. */
    val before: String? = null,
) {
    /**
     * Whether there is anything to match on. A search with nothing finds
     * nothing: every cached item is a feed list's to show, not a search's.
     */
    val hasPredicate: Boolean
        get() = RssRules.ftsQuery(text) != null || unread || flag != null || since != null || before != null
}

/**
 * The last row of a page of search results: a keyset boundary, so a mark
 * made between two pages neither skips a row nor repeats one, as an
 * offset would.
 */
data class RssItemCursor(
    val sortKey: String,
    val feedId: String,
) {
    companion object {
        fun after(item: RssItem): RssItemCursor = RssItemCursor(item.sortKey, item.feedId)
    }
}

/**
 * An [RssItemSearch] over cached feed items: once as the predicate and
 * order [InMemoryRssStore] runs, and once as the SQL [RoomRssStore] runs.
 * Side by side so the two stores cannot drift; the kit's tests run both
 * over the same rows, the SQL on real SQLite built from the exported
 * schema.
 *
 * It reads the index the per-feed search reads, so it covers the items
 * this device has downloaded and nothing older. Only the feeds it is given
 * are read (the subscribed ones), as every list reads them, so a search
 * can find nothing that All Feeds does not list.
 */
object RssSearchQuery {
    /** How many rows a page holds unless the caller says otherwise. */
    const val PAGE_SIZE = 50

    /** A statement and the values it binds, in order. */
    data class Statement(
        val sql: String,
        val binds: List<Any>,
    )

    private const val PUBLISHED_DAY = "substr(i.published_at, 1, 10)"

    /** Newest first as All Feeds lists them, with the feed id to settle two items of one sort key. */
    private const val ORDER = "i.sort_key DESC, i.feed_id DESC"

    /** The same order over items in memory. */
    val order: Comparator<RssItem> = compareByDescending<RssItem> { it.sortKey }.thenByDescending { it.feedId }

    /** Whether [item] comes after the row [cursor] names, in [order]. */
    fun isAfter(
        item: RssItem,
        cursor: RssItemCursor,
    ): Boolean = item.sortKey < cursor.sortKey || (item.sortKey == cursor.sortKey && item.feedId < cursor.feedId)

    /**
     * Whether [item] is one [search] finds. [item] is the store's
     * projection (its read state computed) and [bodyText] the text the
     * index holds for it.
     */
    fun matches(
        search: RssItemSearch,
        item: RssItem,
        bodyText: String,
    ): Boolean {
        if (!search.hasPredicate) return false
        val tokens = RssRules.searchTokens(search.text)
        if (tokens.isNotEmpty()) {
            val words = RssRules.searchTokens(item.title + " " + bodyText)
            if (!tokens.all { token -> words.any { it.startsWith(token) } }) return false
        }
        if (search.unread && item.isRead) return false
        if (search.flag != null && !RssFlagQuery.matches(search.flag, item)) return false
        if (search.since != null || search.before != null) {
            // An item with no date is on no day, so a search narrowed by a
            // day leaves it out, as it would a message.
            if (item.publishedAt.isEmpty()) return false
            val day = RssRules.dayKey(item.publishedAt)
            if (search.since != null && day < search.since) return false
            if (search.before != null && day >= search.before) return false
        }
        return true
    }

    /**
     * One page of [search]'s matches in [feedIds], newest first, starting
     * after [after]. Null when it would match nothing whatever the store
     * holds: nothing to match on, no subscribed feed, or a flag no item
     * can carry.
     */
    fun page(
        search: RssItemSearch,
        feedIds: List<String>,
        limit: Int = PAGE_SIZE,
        after: RssItemCursor? = null,
    ): Statement? {
        val where = where(search, feedIds) ?: return null
        val clauses = where.clauses.toMutableList()
        val binds = where.binds.toMutableList()
        if (after != null) {
            clauses += "(i.sort_key < ? OR (i.sort_key = ? AND i.feed_id < ?))"
            binds.addAll(listOf(after.sortKey, after.sortKey, after.feedId))
        }
        binds.add(limit)
        return Statement(
            "SELECT ${RssDao.ITEM_COLUMNS} FROM ${where.source} WHERE ${clauses.joinToString(" AND ")} " +
                "ORDER BY $ORDER LIMIT ?",
            binds,
        )
    }

    /** How many cached items [search] matches in all: the number beside the rows [page] pages through. */
    fun count(
        search: RssItemSearch,
        feedIds: List<String>,
    ): Statement? {
        val where = where(search, feedIds) ?: return null
        return Statement(
            "SELECT COUNT(*) FROM ${where.source} WHERE ${where.clauses.joinToString(" AND ")}",
            where.binds,
        )
    }

    private class Where(
        val source: String,
        val clauses: List<String>,
        val binds: List<Any>,
    )

    /**
     * The tables, conditions and binds a search reads with. The index is
     * joined only when there are words to look for, so a search by filters
     * alone is a plain read of the items.
     */
    private fun where(
        search: RssItemSearch,
        feedIds: List<String>,
    ): Where? {
        if (!search.hasPredicate || feedIds.isEmpty()) return null
        var source = "rss_items i"
        val clauses = mutableListOf<String>()
        val binds = mutableListOf<Any>()
        RssRules.ftsQuery(search.text)?.let { match ->
            source = "rss_items i JOIN rss_items_fts f ON f.rowid = i.id"
            clauses += "rss_items_fts MATCH ?"
            binds.add(match)
        }
        clauses += "i.feed_id IN (${feedIds.joinToString(", ") { "?" }})"
        binds.addAll(feedIds)
        if (search.unread) clauses += "NOT (${RssDao.READ_EXPRESSION})"
        search.flag?.let { flag ->
            val clause = RssFlagQuery.clause(flag) ?: return null
            clauses += clause.sql
            binds.addAll(clause.binds)
        }
        if (search.since != null || search.before != null) clauses += "i.published_at != ''"
        search.since?.let {
            clauses += "$PUBLISHED_DAY >= ?"
            binds.add(it)
        }
        search.before?.let {
            clauses += "$PUBLISHED_DAY < ?"
            binds.add(it)
        }
        return Where(source, clauses, binds)
    }
}
