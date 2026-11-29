package com.cabalmail.kit.search

import com.cabalmail.kit.models.SearchFilters
import com.cabalmail.kit.rss.RssItemSearch
import com.cabalmail.kit.search.FeedSearchPlan.MailOnlyFilter
import com.cabalmail.kit.settings.FlagCriterion
import com.cabalmail.kit.settings.FlagPalette
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test

/**
 * What the feed half of a search does with the mail half's term and
 * filters (`docs/1.x/post-wave-3/android-parity.md`, leg L7).
 */
class FeedSearchPlanTest {
    @Test
    fun `a term alone is a search for it, trimmed`() {
        assertEquals(
            FeedSearchPlan.Search(RssItemSearch(text = "tide tables")),
            FeedSearchPlan.of("  tide tables ", SearchFilters()),
        )
    }

    @Test
    fun `nothing asked is nothing to search`() {
        assertEquals(FeedSearchPlan.Nothing, FeedSearchPlan.of("", SearchFilters()))
        assertEquals(FeedSearchPlan.Nothing, FeedSearchPlan.of("   ", SearchFilters()))
        // Text with no word in it matches nothing, and is not a search.
        assertEquals(FeedSearchPlan.Nothing, FeedSearchPlan.of("!!", SearchFilters()))
        // A filter field left holding spaces is not set.
        assertEquals(FeedSearchPlan.Nothing, FeedSearchPlan.of("", SearchFilters(since = " ", before = "")))
    }

    @Test
    fun `the four shared filters reach the feed half`() {
        val filters = SearchFilters(unread = true, flagged = true, since = "2026-01-02", before = " 2026-02-01 ")

        assertEquals(
            FeedSearchPlan.Search(
                RssItemSearch(
                    text = "tide",
                    unread = true,
                    flag = FlagCriterion.Slot(FlagPalette.SYSTEM_SLOT),
                    since = "2026-01-02",
                    before = "2026-02-01",
                ),
            ),
            FeedSearchPlan.of("tide", filters),
        )
    }

    @Test
    fun `filters alone are a search with no term`() {
        assertEquals(
            FeedSearchPlan.Search(RssItemSearch(unread = true)),
            FeedSearchPlan.of("", SearchFilters(unread = true)),
        )
        assertEquals(
            FeedSearchPlan.Search(RssItemSearch(since = "2026-01-02")),
            FeedSearchPlan.of("", SearchFilters(since = "2026-01-02")),
        )
    }

    @Test
    fun `each mail-only filter blocks the feed half, and is named`() {
        val each =
            mapOf(
                SearchFilters(from = "a") to MailOnlyFilter.FROM,
                SearchFilters(to = "a") to MailOnlyFilter.TO,
                SearchFilters(subject = "a") to MailOnlyFilter.SUBJECT,
                SearchFilters(hasAttachment = true) to MailOnlyFilter.HAS_ATTACHMENT,
            )
        for ((filters, name) in each) {
            assertEquals(FeedSearchPlan.Blocked(listOf(name)), FeedSearchPlan.of("tide", filters), "$name")
        }
        assertEquals(
            FeedSearchPlan.Blocked(listOf(MailOnlyFilter.FOLDER_ONLY)),
            FeedSearchPlan.of("tide", SearchFilters(), folderOnly = true),
        )
    }

    @Test
    fun `several mail-only filters are named in the sheet's order`() {
        val filters = SearchFilters(hasAttachment = true, subject = "s", to = "t", from = "f", unread = true)

        assertEquals(
            FeedSearchPlan.Blocked(MailOnlyFilter.entries),
            FeedSearchPlan.of("tide", filters, folderOnly = true),
        )
    }

    @Test
    fun `a mail-only field holding only spaces blocks nothing`() {
        assertEquals(
            FeedSearchPlan.Search(RssItemSearch(text = "tide")),
            FeedSearchPlan.of("tide", SearchFilters(from = " ", to = "", subject = "  ")),
        )
    }

    @Test
    fun `clearing the mail-only filters keeps the four that are shared`() {
        val filters =
            SearchFilters(
                from = "f",
                to = "t",
                subject = "s",
                hasAttachment = true,
                unread = true,
                flagged = true,
                since = "2026-01-02",
                before = "2026-02-01",
                keyword = "cabal-flag-01",
                anyFlag = true,
            )

        val cleared = FeedSearchPlan.clearingMailOnly(filters)

        assertEquals(
            SearchFilters(
                unread = true,
                flagged = true,
                since = "2026-01-02",
                before = "2026-02-01",
                keyword = "cabal-flag-01",
                anyFlag = true,
            ),
            cleared,
        )
        assertEquals(emptyList<MailOnlyFilter>(), FeedSearchPlan.mailOnly(cleared))
    }

    @Test
    fun `a flag filter is one criterion, the narrowest set`() {
        fun flag(filters: SearchFilters) = (FeedSearchPlan.of("", filters) as FeedSearchPlan.Search).search.flag

        assertEquals(FlagCriterion.Slot(FlagPalette.SYSTEM_SLOT), flag(SearchFilters(flagged = true)))
        assertEquals(FlagCriterion.Slot("cabal-flag-03"), flag(SearchFilters(keyword = "cabal-flag-03")))
        assertEquals(FlagCriterion.AnyFlag, flag(SearchFilters(anyFlag = true)))
        assertEquals(FlagCriterion.Slot(FlagPalette.SYSTEM_SLOT), flag(SearchFilters(flagged = true, anyFlag = true)))
        assertEquals(
            FlagCriterion.Slot("cabal-flag-03"),
            flag(SearchFilters(keyword = "cabal-flag-03", flagged = true, anyFlag = true)),
        )
    }
}
