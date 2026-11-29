package com.cabalmail.kit.search

import com.cabalmail.kit.models.SearchFilters
import com.cabalmail.kit.rss.RssItemSearch
import com.cabalmail.kit.settings.FlagCriterion
import com.cabalmail.kit.settings.FlagPalette

/**
 * What the feed half of a search does with the term and filters the mail
 * half was given (`docs/1.x/post-wave-3/flags-and-cross-media.md`,
 * decision 17; the Kotlin sibling of the Apple app's `FeedSearchPlan`).
 *
 * Four of search's filters mean the same thing for an article as for a
 * message: Unread, the flag, Since and Before (by the day it was
 * published). The rest describe a message, and no article can satisfy
 * them, so with one set the feed half does not search at all, and says
 * which filter stops it.
 */
sealed interface FeedSearchPlan {
    /** No term and no filter that applies: nothing has been asked. */
    data object Nothing : FeedSearchPlan

    /** A filter only a message can pass is set; [filters] in the filter sheet's order. */
    data class Blocked(
        val filters: List<MailOnlyFilter>,
    ) : FeedSearchPlan

    data class Search(
        val search: RssItemSearch,
    ) : FeedSearchPlan

    /** The filters that narrow mail alone, in the filter sheet's order. */
    enum class MailOnlyFilter {
        FROM,
        TO,
        SUBJECT,
        HAS_ATTACHMENT,
        FOLDER_ONLY,
    }

    companion object {
        /**
         * The plan for [text] under [filters]. [folderOnly] is the sheet's
         * "Only in" switch, which the mail search sends as a folder and
         * not as one of [filters].
         */
        fun of(
            text: String,
            filters: SearchFilters,
            folderOnly: Boolean = false,
        ): FeedSearchPlan {
            val blocking = mailOnly(filters, folderOnly)
            if (blocking.isNotEmpty()) return Blocked(blocking)
            val search =
                RssItemSearch(
                    text = text.trim(),
                    unread = filters.unread,
                    flag = flag(filters),
                    since = filters.since.set(),
                    before = filters.before.set(),
                )
            return if (search.hasPredicate) Search(search) else Nothing
        }

        /** The mail-only filters that are set, in the sheet's order. */
        fun mailOnly(
            filters: SearchFilters,
            folderOnly: Boolean = false,
        ): List<MailOnlyFilter> =
            buildList {
                if (filters.from.set() != null) add(MailOnlyFilter.FROM)
                if (filters.to.set() != null) add(MailOnlyFilter.TO)
                if (filters.subject.set() != null) add(MailOnlyFilter.SUBJECT)
                if (filters.hasAttachment) add(MailOnlyFilter.HAS_ATTACHMENT)
                if (folderOnly) add(MailOnlyFilter.FOLDER_ONLY)
            }

        /**
         * [filters] with every mail-only one put back to its default, so
         * the feed half can search again: what the blocked line's button
         * does. The caller turns "Only in" off beside it.
         */
        fun clearingMailOnly(filters: SearchFilters): SearchFilters =
            filters.copy(from = null, to = null, subject = null, hasAttachment = false)

        /**
         * The built-in flag's checkbox and a list's flag pick are one
         * criterion here. A search sets at most one of the three fields
         * (the filter sheet offers the built-in flag alone); should two
         * arrive, the narrower is taken, a flag of the user's own first.
         */
        private fun flag(filters: SearchFilters): FlagCriterion? =
            when {
                filters.keyword.set() != null -> FlagCriterion.Slot(filters.keyword.orEmpty().trim())
                filters.flagged -> FlagCriterion.Slot(FlagPalette.SYSTEM_SLOT)
                filters.anyFlag -> FlagCriterion.AnyFlag
                else -> null
            }

        /** A text filter as the search sees it: trimmed, and null when there is nothing in it. */
        private fun String?.set(): String? = this?.trim()?.takeIf { it.isNotEmpty() }
    }
}
