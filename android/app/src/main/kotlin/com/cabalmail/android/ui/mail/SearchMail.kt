package com.cabalmail.android.ui.mail

import com.cabalmail.android.AppContainer
import com.cabalmail.android.ui.flagged.ContainerFlaggedMail
import com.cabalmail.android.ui.flagged.FlaggedMail
import com.cabalmail.kit.models.Envelope
import com.cabalmail.kit.models.SearchFilters
import com.cabalmail.kit.models.SearchResult

/**
 * The mail half of search, as the view model needs it: one page of the
 * server's search, and the writes a result's row can make. Every write
 * names the row's own folder, since results span folders. Narrow, so the
 * view model unit-tests against a scripted one.
 */
interface SearchMail {
    /**
     * One page of `/search_envelopes`. A null [folder] searches every
     * subscribed folder but Trash; [cursor] is the one the page before
     * returned.
     */
    suspend fun search(
        text: String?,
        filters: SearchFilters,
        folder: String?,
        cursor: String?,
    ): SearchResult

    /** Sets or clears [flag] on a message; [patched] is the envelope as the change leaves it. */
    suspend fun setFlag(
        folder: String,
        patched: Envelope,
        flag: String,
        value: Boolean,
    )

    suspend fun move(
        folder: String,
        uid: Long,
        destination: String,
        markSeen: Boolean,
    )

    /** Deletes for good; only ever asked for a message in Trash. */
    suspend fun purge(
        folder: String,
        uid: Long,
    )
}

/**
 * [SearchMail] over the app's API client. The writes are the Flagged
 * view's ([ContainerFlaggedMail]): each is announced on the mail bus
 * before the server confirms, so the folder's own list follows at once,
 * and a failure asks that folder's viewers to read true state again.
 */
internal class ContainerSearchMail(
    private val container: AppContainer,
    private val writes: FlaggedMail = ContainerFlaggedMail(container),
) : SearchMail {
    override suspend fun search(
        text: String?,
        filters: SearchFilters,
        folder: String?,
        cursor: String?,
    ): SearchResult =
        container.requireApi().searchEnvelopes(text = text, filters = filters, folder = folder, cursor = cursor)

    override suspend fun setFlag(
        folder: String,
        patched: Envelope,
        flag: String,
        value: Boolean,
    ) = writes.setFlag(folder, patched, flag, value)

    override suspend fun move(
        folder: String,
        uid: Long,
        destination: String,
        markSeen: Boolean,
    ) = writes.move(folder, uid, destination, markSeen)

    override suspend fun purge(
        folder: String,
        uid: Long,
    ) = writes.purge(folder, uid)
}
