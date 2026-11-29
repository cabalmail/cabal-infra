package com.cabalmail.android.ui.mail

import com.cabalmail.kit.search.FeedSearchPlan
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

/**
 * The rules of search's control and its sectioned results
 * (`docs/1.x/post-wave-3/android-parity.md`, leg L7), apart from Compose.
 */
class SearchSectionsTest {
    @Test
    fun `All covers both halves, Mail and Feeds one each`() {
        assertEquals(
            listOf(true to true, true to false, false to true),
            listOf(SearchMedium.ALL, SearchMedium.MAIL, SearchMedium.FEEDS).map { it.coversMail to it.coversFeeds },
        )
    }

    @Test
    fun `a route names the scope a search opens on, and each door has its own fallback`() {
        for (medium in SearchMedium.entries) {
            assertEquals(medium, SearchMedium.fromToken(medium.token, fallback = SearchMedium.MAIL))
        }
        assertEquals(SearchMedium.MAIL, SearchMedium.fromToken(null, fallback = SearchMedium.MAIL))
        assertEquals(SearchMedium.FEEDS, SearchMedium.fromToken(null, fallback = SearchMedium.FEEDS))
        assertEquals(SearchMedium.FEEDS, SearchMedium.fromToken("everything", fallback = SearchMedium.FEEDS))
    }

    @Test
    fun `the routes carry the folder and the scope`() {
        val encode: (String) -> String = { it.replace("/", "%2F") }

        assertEquals("search?front=mail", SearchRoutes.fromMail(null, SearchMedium.MAIL, encode))
        assertEquals("search?front=all", SearchRoutes.fromMail(null, SearchMedium.ALL, encode))
        assertEquals(
            "search?folder=Lists%2FTides&front=mail",
            SearchRoutes.fromMail("Lists/Tides", SearchMedium.MAIL, encode),
        )
        assertEquals("feeds/search?front=feeds", SearchRoutes.fromFeeds(SearchMedium.FEEDS))
        assertEquals("feeds/search?front=all", SearchRoutes.fromFeeds(SearchMedium.ALL))
        // Each built route is one its pattern matches: the same path, the same argument names.
        assertTrue(SearchRoutes.FROM_MAIL.startsWith("search?"))
        assertTrue(SearchRoutes.FROM_FEEDS.startsWith("feeds/search?"))
        for (argument in listOf("folder={folder}", "front={front}")) {
            assertTrue(argument in SearchRoutes.FROM_MAIL)
        }
        assertTrue("front={front}" in SearchRoutes.FROM_FEEDS)
    }

    @Test
    fun `a section shows its first five under All and every loaded row otherwise`() {
        val rows = (1..8).toList()

        assertEquals(listOf(1, 2, 3, 4, 5), SearchSections.shown(rows, SearchMedium.ALL))
        assertEquals(rows, SearchSections.shown(rows, SearchMedium.MAIL))
        assertEquals(rows, SearchSections.shown(rows, SearchMedium.FEEDS))
        assertEquals(listOf(1, 2), SearchSections.shown(listOf(1, 2), SearchMedium.ALL))
    }

    @Test
    fun `nothing matched only when both halves were asked and both came back empty`() {
        val mail =
            listOf(
                MailSectionStatus.NotAsked,
                MailSectionStatus.Searching,
                MailSectionStatus.Failed("down"),
                MailSectionStatus.Empty,
                MailSectionStatus.Rows(emptyList(), 0, false),
            )
        val feed =
            listOf(
                FeedSectionStatus.NotAsked,
                FeedSectionStatus.Loading,
                FeedSectionStatus.Blocked(listOf(FeedSearchPlan.MailOnlyFilter.FROM)),
                FeedSectionStatus.Empty,
                FeedSectionStatus.Rows(emptyList(), 0),
            )
        for (m in mail) {
            for (f in feed) {
                val both = m == MailSectionStatus.Empty && f == FeedSectionStatus.Empty
                assertEquals(both, SearchSections.nothingMatched(m, f), "$m, $f")
            }
        }
        assertFalse(SearchSections.nothingMatched(MailSectionStatus.Failed("down"), FeedSectionStatus.Empty))
    }

    @Test
    fun `a count carries a plus sign only when the server stopped counting`() {
        assertEquals("293", SearchSections.countText(293, truncated = false))
        assertEquals("5000+", SearchSections.countText(5000, truncated = true))
        assertEquals("1", SearchSections.countText(1, truncated = false))
    }
}
