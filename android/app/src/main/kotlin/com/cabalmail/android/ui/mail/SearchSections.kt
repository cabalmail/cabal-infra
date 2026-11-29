package com.cabalmail.android.ui.mail

import android.net.Uri
import com.cabalmail.kit.models.Envelope
import com.cabalmail.kit.models.RssItem
import com.cabalmail.kit.models.SearchFilters
import com.cabalmail.kit.search.FeedSearchPlan

/**
 * What a search covers (`docs/1.x/post-wave-3/android-parity.md`, leg L7;
 * `flags-and-cross-media.md`, decision 17): mail, the feeds, or both. The
 * control under the search field picks one. A search opens on the medium
 * of the screen it was opened from, and on [ALL] from the Flagged view,
 * which belongs to neither.
 */
enum class SearchMedium(
    /** The value the search routes carry. */
    val token: String,
) {
    ALL("all"),
    MAIL("mail"),
    FEEDS("feeds"),
    ;

    val coversMail: Boolean get() = this != FEEDS
    val coversFeeds: Boolean get() = this != MAIL

    companion object {
        /** The medium a route names; [fallback] for a route that names none this build knows. */
        fun fromToken(
            token: String?,
            fallback: SearchMedium,
        ): SearchMedium = entries.firstOrNull { it.token == token } ?: fallback
    }
}

/**
 * Search's two doors. It is one screen, reached from Mail's lists and
 * from the feed lists, and from the Flagged view behind either. Each side
 * has a route of its own so that Back returns to the screen the search was
 * opened from and the bar or rail keeps that medium lit, as the Flagged
 * view's two routes do.
 */
object SearchRoutes {
    /** From Mail: the folder the search was opened over, if any, and the scope it opens on. */
    const val FROM_MAIL = "search?folder={folder}&front={front}"

    /** From Feeds. */
    const val FROM_FEEDS = "feeds/search?front={front}"

    fun fromMail(
        folder: String?,
        front: SearchMedium,
        encode: (String) -> String = Uri::encode,
    ): String =
        if (folder == null) {
            "search?front=${front.token}"
        } else {
            "search?folder=${encode(folder)}&front=${front.token}"
        }

    fun fromFeeds(front: SearchMedium): String = "feeds/search?front=${front.token}"
}

/** What a search was submitted with: the term and the filters both halves read. */
data class SearchSubmission(
    val text: String,
    val filters: SearchFilters,
    /** Restricted to the folder the search was opened over. */
    val folderOnly: Boolean,
)

/** What the Mail section of the results has to show. */
sealed interface MailSectionStatus {
    /** No search has asked for mail. */
    data object NotAsked : MailSectionStatus

    /** The first page of a search is out. */
    data object Searching : MailSectionStatus

    /** The search failed with nothing to show; [message] is the failure in words. */
    data class Failed(
        val message: String,
    ) : MailSectionStatus

    data object Empty : MailSectionStatus

    /**
     * [shown] is the section's rows and [total] how many messages matched
     * in all, at least as many as are loaded. With [truncated] the server
     * stopped counting at its cap, and the true number is larger.
     */
    data class Rows(
        val shown: List<Envelope>,
        val total: Int,
        val truncated: Boolean,
    ) : MailSectionStatus
}

/** What the Feeds section of the results has to show. */
sealed interface FeedSectionStatus {
    /** No search has asked for feeds, or the one that did had nothing to match on. */
    data object NotAsked : FeedSectionStatus

    /** A search is reading the device. */
    data object Loading : FeedSectionStatus

    /** A filter only a message can pass is set, so the feeds were not searched. */
    data class Blocked(
        val filters: List<FeedSearchPlan.MailOnlyFilter>,
    ) : FeedSectionStatus

    data object Empty : FeedSectionStatus

    /** [shown] is the section's rows and [total] how many downloaded articles matched in all. */
    data class Rows(
        val shown: List<RssItem>,
        val total: Int,
    ) : FeedSectionStatus
}

/** The rules of the sectioned results, apart from Compose so they unit-test. */
object SearchSections {
    /** How many rows a section shows under All, above its "Show all" row. */
    const val SECTION_ROWS = 5

    /**
     * Whether All has nothing at all to show: both halves were asked and
     * neither matched. One placeholder then stands for both sections.
     */
    fun nothingMatched(
        mail: MailSectionStatus,
        feed: FeedSectionStatus,
    ): Boolean = mail == MailSectionStatus.Empty && feed == FeedSectionStatus.Empty

    /** The rows a section shows under [medium]: its first few under All, every one loaded otherwise. */
    fun <T> shown(
        rows: List<T>,
        medium: SearchMedium,
    ): List<T> = if (medium == SearchMedium.ALL) rows.take(SECTION_ROWS) else rows

    /** A count as a section draws it: the number, with a plus sign when the server stopped counting. */
    fun countText(
        total: Int,
        truncated: Boolean,
    ): String = if (truncated) "$total+" else total.toString()
}
