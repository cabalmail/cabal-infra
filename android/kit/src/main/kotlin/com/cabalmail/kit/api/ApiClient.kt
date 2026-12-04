package com.cabalmail.kit.api

import com.cabalmail.kit.CabalmailException
import com.cabalmail.kit.auth.AuthService
import com.cabalmail.kit.models.Address
import com.cabalmail.kit.models.AddressList
import com.cabalmail.kit.models.Agent
import com.cabalmail.kit.models.AgentAccessLevel
import com.cabalmail.kit.models.AgentAccessSettings
import com.cabalmail.kit.models.AgentAccessWire
import com.cabalmail.kit.models.AgentWire
import com.cabalmail.kit.models.AllowancesReply
import com.cabalmail.kit.models.Attachment
import com.cabalmail.kit.models.AttachmentList
import com.cabalmail.kit.models.BulkResult
import com.cabalmail.kit.models.ComposeFields
import com.cabalmail.kit.models.DomainAllowance
import com.cabalmail.kit.models.Envelope
import com.cabalmail.kit.models.FeedRule
import com.cabalmail.kit.models.FolderList
import com.cabalmail.kit.models.FolderStatus
import com.cabalmail.kit.models.MessageContent
import com.cabalmail.kit.models.MessagePage
import com.cabalmail.kit.models.MintedAgentToken
import com.cabalmail.kit.models.MyDomains
import com.cabalmail.kit.models.NavState
import com.cabalmail.kit.models.PoolUser
import com.cabalmail.kit.models.Preferences
import com.cabalmail.kit.models.PreferencesSaveResult
import com.cabalmail.kit.models.PreferencesUpdate
import com.cabalmail.kit.models.PushEnvelope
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
import com.cabalmail.kit.models.RssWire
import com.cabalmail.kit.models.Rule
import com.cabalmail.kit.models.RuleSet
import com.cabalmail.kit.models.SaveDraftResult
import com.cabalmail.kit.models.SearchFilters
import com.cabalmail.kit.models.SearchResult
import com.cabalmail.kit.models.SendOutcome
import com.cabalmail.kit.models.UploadGrant
import com.cabalmail.kit.models.UploadGrantList
import com.cabalmail.kit.models.UsersReply
import com.cabalmail.kit.rss.RssClient
import com.cabalmail.kit.rss.RssFlagRefusal
import io.ktor.client.HttpClient
import io.ktor.client.request.header
import io.ktor.client.request.put
import io.ktor.client.request.request
import io.ktor.client.request.setBody
import io.ktor.client.statement.HttpResponse
import io.ktor.client.statement.bodyAsText
import io.ktor.http.ContentType
import io.ktor.http.HttpMethod
import io.ktor.http.HttpStatusCode
import io.ktor.http.contentType
import io.ktor.http.encodedPath
import io.ktor.http.isSuccess
import io.ktor.http.takeFrom
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonObjectBuilder
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.add
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.int
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put

/**
 * The Lambda API surface — the Kotlin sibling of the Apple kit's
 * `URLSessionApiClient` and the React `ApiClient`.
 *
 * Wire conventions (see those clients and `lambda/api/_shared/helper.py`):
 * the `Authorization` header carries the raw Cognito ID token (no `Bearer`
 * prefix); folder paths travel in `/`-delimited display form; a 401 is
 * replayed once after a forced token refresh; success is any 2xx (`/new`
 * returns 201, `/revoke` 202).
 */
class ApiClient(
    baseUrl: String,
    /** The `host` value mail endpoints expect (`Config.imapHost`). */
    private val host: String,
    private val authService: AuthService,
    private val httpClient: HttpClient,
    /**
     * Invoked when a request cannot be made because the session is over —
     * whichever half of the round trip found out. The server rejecting a
     * freshly refreshed token is one way; Cognito refusing the refresh in
     * the first place is the other, and is what an ordinary expiry looks
     * like, so both have to reach the UI (#1476).
     */
    private val onAuthExpired: (() -> Unit)? = null,
) : RssClient {
    private val baseUrl = baseUrl.trimEnd('/')

    private val json = Json { ignoreUnknownKeys = true }

    // Request bodies: skip nulls (partial updates merge server-side), keep
    // defaults (compose requires empty lists to be present on the wire).
    private val bodyJson =
        Json {
            ignoreUnknownKeys = true
            encodeDefaults = true
            explicitNulls = false
        }

    // ----------------------------------------------------------------- core

    private suspend fun call(
        method: HttpMethod,
        path: String,
        query: Map<String, String> = emptyMap(),
        body: JsonObject? = null,
    ): String = reply(method, path, query, body).text

    /** A response's status and body. */
    private class Reply(
        val status: Int,
        val text: String,
    )

    /**
     * [call], answering the status too. A response with status [alsoTaken]
     * is answered like a success instead of thrown: for an endpoint whose
     * refusal carries a body the caller reads.
     */
    private suspend fun reply(
        method: HttpMethod,
        path: String,
        query: Map<String, String> = emptyMap(),
        body: JsonObject? = null,
        alsoTaken: Int? = null,
    ): Reply =
        // One signal for the whole call, so every way a request can die of an
        // expired session reaches the UI — including the common one, where
        // minting the token throws before a request is ever sent.
        try {
            attempt(method, path, query, body, alsoTaken)
        } catch (expired: CabalmailException.AuthExpired) {
            onAuthExpired?.invoke()
            throw expired
        }

    private suspend fun attempt(
        method: HttpMethod,
        path: String,
        query: Map<String, String>,
        body: JsonObject?,
        alsoTaken: Int?,
    ): Reply {
        var token = authService.currentIdToken()
        var response = execute(method, path, query, body, token)
        if (response.status == HttpStatusCode.Unauthorized) {
            // The server rejected a token the client believed fresh: refresh
            // once and replay. A second 401 is a real expiry.
            token = authService.forceRefreshedIdToken()
            response = execute(method, path, query, body, token)
            if (response.status == HttpStatusCode.Unauthorized) {
                throw CabalmailException.AuthExpired()
            }
        }
        val text = response.bodyAsText()
        if (!response.status.isSuccess() && response.status.value != alsoTaken) {
            throw mapError(response.status.value, text, response.headers["Retry-After"])
        }
        return Reply(response.status.value, text)
    }

    private suspend fun execute(
        method: HttpMethod,
        path: String,
        query: Map<String, String>,
        body: JsonObject?,
        token: String,
    ): HttpResponse =
        httpClient.request {
            this.method = method
            url {
                takeFrom(baseUrl)
                encodedPath = "$encodedPath/${path.trimStart('/')}"
                query.forEach { (key, value) -> parameters.append(key, value) }
            }
            header("Authorization", token)
            if (body != null) {
                contentType(ContentType.Application.Json)
                setBody(body.toString())
            }
        }

    private fun mapError(
        status: Int,
        text: String,
        retryAfter: String?,
    ): CabalmailException {
        val obj = runCatching { json.parseToJsonElement(text).jsonObject }.getOrNull()
        val message =
            obj?.let {
                it.stringOrNull("status") ?: it.stringOrNull("Error") ?: it.stringOrNull("message")
            } ?: text
        if (status == 503 && obj?.stringOrNull("status") == "maintenance") {
            return CabalmailException.Maintenance(
                retryAfterSeconds = retryAfter?.toIntOrNull(),
                message = message,
            )
        }
        return CabalmailException.ApiError(
            httpStatus = status,
            message = message,
            code = obj?.stringOrNull("code"),
            flags = obj?.stringList("flags").orEmpty(),
        )
    }

    /** [slots] under [key], sorted; nothing when there are none. */
    private fun JsonObjectBuilder.putSlots(
        key: String,
        slots: Set<String>,
    ) {
        if (slots.isEmpty()) return
        put(key, buildJsonArray { slots.sorted().forEach { add(it) } })
    }

    /** The strings of the array under [key]; null when there is none, or it is not an array. */
    private fun JsonObject.stringList(key: String): List<String>? =
        (this[key] as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.contentOrNull }

    private fun JsonObject.stringOrNull(key: String): String? = this[key]?.jsonPrimitive?.contentOrNull

    private inline fun <reified T> decode(text: String): T =
        try {
            json.decodeFromString<T>(text)
        } catch (exception: Exception) {
            throw CabalmailException.DecodingError("Could not decode API response", exception)
        }

    /** RSS payloads decode leniently: an unknown enum value reads as the field's default. */
    private inline fun <reified T> decodeRss(text: String): T =
        try {
            RssWire.json.decodeFromString<T>(text)
        } catch (exception: Exception) {
            throw CabalmailException.DecodingError("Could not decode RSS response", exception)
        }

    // ------------------------------------------------------------ addresses

    suspend fun listAddresses(): List<Address> = decode<AddressList>(call(HttpMethod.Get, "list")).items

    /** Creates `username@subdomain.tld`; returns the derived address. */
    suspend fun newAddress(
        username: String,
        subdomain: String,
        tld: String,
        comment: String,
    ): String {
        val text =
            call(
                HttpMethod.Post,
                "new",
                body =
                    buildJsonObject {
                        put("username", username)
                        put("subdomain", subdomain)
                        put("tld", tld)
                        put("comment", comment)
                        put("address", "$username@$subdomain.$tld")
                    },
            )
        return json.parseToJsonElement(text).jsonObject.stringOrNull("address")
            ?: throw CabalmailException.DecodingError("Missing address in response")
    }

    suspend fun setFavorite(
        address: String,
        favorite: Boolean,
    ) {
        call(
            HttpMethod.Put,
            "set_favorite",
            body =
                buildJsonObject {
                    put("address", address)
                    put("favorite", favorite)
                },
        )
    }

    suspend fun revokeAddress(address: String) {
        call(HttpMethod.Delete, "revoke", body = buildJsonObject { put("address", address) })
    }

    /**
     * Mail apexes the caller is entitled to mint addresses on (the `/new`
     * Lambda rejects the rest). Intersect with `Config.mailDomains` for
     * the picker.
     */
    suspend fun listMyDomains(): List<String> = decode<MyDomains>(call(HttpMethod.Get, "list_my_domains")).domains

    /** BIMI logo URL for a sender domain, or null when there is none. */
    suspend fun fetchBimi(senderDomain: String): String? {
        val text = call(HttpMethod.Get, "fetch_bimi", query = mapOf("sender_domain" to senderDomain))
        return json.parseToJsonElement(text).jsonObject.stringOrNull("url")
    }

    // -------------------------------------------------------------- folders

    suspend fun listFolders(): FolderList = decode(call(HttpMethod.Get, "list_folders", query = mapOf("host" to host)))

    suspend fun folderStatus(
        folder: String,
        includeFlagged: Boolean = false,
    ): FolderStatus {
        val query = mutableMapOf("host" to host, "folder" to folder)
        if (includeFlagged) {
            query["flagged"] = "1"
        }
        return decode(call(HttpMethod.Get, "folder_status", query = query))
    }

    suspend fun newFolder(
        name: String,
        parent: String = "",
    ): FolderList =
        decode(
            call(
                HttpMethod.Put,
                "new_folder",
                body =
                    buildJsonObject {
                        put("host", host)
                        put("name", name)
                        put("parent", parent)
                    },
            ),
        )

    suspend fun deleteFolder(name: String): FolderList =
        decode(
            call(
                HttpMethod.Delete,
                "delete_folder",
                body =
                    buildJsonObject {
                        put("host", host)
                        put("name", name)
                    },
            ),
        )

    suspend fun subscribeFolder(folder: String) {
        call(
            HttpMethod.Put,
            "subscribe_folder",
            body =
                buildJsonObject {
                    put("host", host)
                    put("folder", folder)
                },
        )
    }

    suspend fun unsubscribeFolder(folder: String) {
        call(
            HttpMethod.Put,
            "unsubscribe_folder",
            body =
                buildJsonObject {
                    put("host", host)
                    put("folder", folder)
                },
        )
    }

    // ------------------------------------------------------------- messages

    /**
     * UIDs in [folder], sorted server-side. [descending] maps to the wire's
     * `"REVERSE "` sort order; [sortField] is one of the IMAP SORT keys
     * (ARRIVAL, CC, DATE, FROM, SIZE, SUBJECT, TO).
     */
    suspend fun listMessages(
        folder: String,
        sortField: String = "ARRIVAL",
        descending: Boolean = true,
        offset: Int? = null,
        limit: Int? = null,
    ): MessagePage {
        val query =
            mutableMapOf(
                "host" to host,
                "folder" to folder,
                "sort_order" to if (descending) "REVERSE " else "",
                "sort_field" to sortField,
            )
        offset?.let { query["offset"] = it.toString() }
        limit?.let { query["limit"] = it.toString() }
        return decode(call(HttpMethod.Get, "list_messages", query = query))
    }

    /** Envelopes keyed by UID. The `ids` wire format is a JSON-array string. */
    suspend fun listEnvelopes(
        folder: String,
        ids: List<Long>,
    ): Map<Long, Envelope> {
        if (ids.isEmpty()) {
            return emptyMap()
        }
        val text =
            call(
                HttpMethod.Get,
                "list_envelopes",
                query =
                    mapOf(
                        "host" to host,
                        "folder" to folder,
                        "ids" to ids.joinToString(",", prefix = "[", postfix = "]"),
                    ),
            )
        val map = json.parseToJsonElement(text).jsonObject["envelopes"]?.jsonObject ?: JsonObject(emptyMap())
        return map.entries.associate { (uid, element) ->
            uid.toLong() to json.decodeFromJsonElement(Envelope.serializer(), element)
        }
    }

    /**
     * Structured search. Null [folder] searches the subscribed folders
     * (excluding Trash) newest-first; [cursor] is the opaque page cursor
     * from the previous result.
     */
    suspend fun searchEnvelopes(
        text: String? = null,
        filters: SearchFilters = SearchFilters(),
        folder: String? = null,
        limit: Int? = null,
        cursor: String? = null,
    ): SearchResult {
        val query = mutableMapOf("host" to host)
        folder?.let { query["folder"] = it }
        text?.takeIf { it.isNotBlank() }?.let { query["text"] = it }
        filters.from?.let { query["from"] = it }
        filters.to?.let { query["to"] = it }
        filters.subject?.let { query["subject"] = it }
        filters.since?.let { query["since"] = it }
        filters.before?.let { query["before"] = it }
        if (filters.unread) {
            query["unread"] = "1"
        }
        if (filters.flagged) {
            query["flagged"] = "1"
        }
        if (filters.hasAttachment) {
            query["has_attachment"] = "1"
        }
        filters.keyword?.let { query["keyword"] = it }
        if (filters.anyFlag) {
            query["any_flag"] = "1"
        }
        limit?.let { query["limit"] = it.toString() }
        cursor?.let { query["cursor"] = it }
        return decode(call(HttpMethod.Get, "search_envelopes", query = query))
    }

    suspend fun fetchMessage(
        folder: String,
        uid: Long,
    ): MessageContent =
        decode(
            call(
                HttpMethod.Get,
                "fetch_message",
                query = mapOf("host" to host, "folder" to folder, "id" to uid.toString()),
            ),
        )

    suspend fun listAttachments(
        folder: String,
        uid: Long,
    ): List<Attachment> =
        decode<AttachmentList>(
            call(
                HttpMethod.Get,
                "list_attachments",
                query = mapOf("host" to host, "folder" to folder, "id" to uid.toString()),
            ),
        ).attachments

    /** Presigned S3 URL for an attachment; fetch it with NO auth header. */
    suspend fun fetchAttachmentUrl(
        folder: String,
        uid: Long,
        index: Int,
        filename: String,
    ): String =
        urlOf(
            call(
                HttpMethod.Get,
                "fetch_attachment",
                query =
                    mapOf(
                        "host" to host,
                        "folder" to folder,
                        "id" to uid.toString(),
                        "index" to index.toString(),
                        "filename" to filename,
                    ),
            ),
        )

    /** Presigned URL for an inline image by Content-ID. */
    suspend fun fetchInlineImageUrl(
        folder: String,
        uid: Long,
        contentId: String,
    ): String {
        val bracketed = if (contentId.startsWith("<")) contentId else "<$contentId>"
        return urlOf(
            call(
                HttpMethod.Get,
                "fetch_inline_image",
                query =
                    mapOf(
                        "host" to host,
                        "folder" to folder,
                        "id" to uid.toString(),
                        "index" to bracketed,
                    ),
            ),
        )
    }

    private fun urlOf(text: String): String {
        val url =
            json.parseToJsonElement(text).jsonObject.stringOrNull("url")
                ?: throw CabalmailException.DecodingError("Missing url in response")
        // The Lambda degrades a signing failure to the literal "Error".
        if (!url.startsWith("http")) {
            throw CabalmailException.ApiError(httpStatus = 200, message = "Could not sign URL")
        }
        return url
    }

    // ------------------------------------------------------------ mutations

    /** Sets ([set] = true) or clears one IMAP flag on [ids]. */
    suspend fun setFlag(
        folder: String,
        ids: List<Long>,
        flag: String,
        set: Boolean,
    ): BulkResult =
        decode(
            call(
                HttpMethod.Put,
                "set_flag",
                body =
                    buildJsonObject {
                        put("host", host)
                        put("folder", folder)
                        putIds(ids)
                        put("flag", flag)
                        put("op", if (set) "set" else "unset")
                    },
            ),
        )

    suspend fun moveMessages(
        source: String,
        destination: String,
        ids: List<Long>,
        markSeen: Boolean? = null,
    ): BulkResult =
        decode(
            call(
                HttpMethod.Put,
                "move_messages",
                body =
                    buildJsonObject {
                        put("host", host)
                        put("source", source)
                        put("destination", destination)
                        putIds(ids)
                        markSeen?.let { put("mark_seen", it) }
                    },
            ),
        )

    /** Permanent expunge; the server accepts only the `Trash` folder. */
    suspend fun purgeMessages(
        folder: String,
        ids: List<Long>,
    ) {
        call(
            HttpMethod.Delete,
            "purge_messages",
            body =
                buildJsonObject {
                    put("host", host)
                    put("folder", folder)
                    putIds(ids)
                },
        )
    }

    suspend fun emptyTrash(folder: String) {
        call(
            HttpMethod.Delete,
            "empty_trash",
            body =
                buildJsonObject {
                    put("host", host)
                    put("folder", folder)
                },
        )
    }

    /**
     * Sets `\Seen` on every unseen message in [folder] in one server-side
     * pass (the mail twin of `/rss_mark_all_read`); returns how many the
     * server flipped. [folder] is the display path, `/`-separated.
     */
    suspend fun markFolderRead(folder: String): Int {
        val text =
            call(
                HttpMethod.Put,
                "mark_folder_read",
                body =
                    buildJsonObject {
                        put("host", host)
                        put("folder", folder)
                    },
            )
        return json
            .parseToJsonElement(text)
            .jsonObject["flipped"]
            ?.jsonPrimitive
            ?.intOrNull ?: 0
    }

    private fun kotlinx.serialization.json.JsonObjectBuilder.putIds(ids: List<Long>) {
        put("ids", bodyJson.encodeToJsonElement(ids))
    }

    // -------------------------------------------------------------- compose

    /**
     * Sends [fields]. When re-sending a synced draft, [discardDraftUid] /
     * [discardDraftUidValidity] name the Drafts copy `/send` should expunge
     * after delivery. HTTP 409 (an earlier submission still in flight) maps
     * to [SendOutcome.DuplicateInFlight] — keep the message and retry.
     */
    suspend fun send(
        fields: ComposeFields,
        discardDraftUid: Long? = null,
        discardDraftUidValidity: Long? = null,
    ): SendOutcome {
        val body =
            JsonObject(
                bodyJson.encodeToJsonElement(fields).jsonObject +
                    buildJsonObject {
                        put("host", host)
                        discardDraftUid?.let { put("discard_draft_uid", it) }
                        discardDraftUidValidity?.let { put("discard_draft_uidvalidity", it) }
                    },
            )
        val text =
            try {
                call(HttpMethod.Put, "send", body = body)
            } catch (exception: CabalmailException.ApiError) {
                if (exception.httpStatus == 409) {
                    return SendOutcome.DuplicateInFlight
                }
                throw exception
            }
        val duplicate =
            json
                .parseToJsonElement(text)
                .jsonObject["duplicate"]
                ?.jsonPrimitive
                ?.boolean ?: false
        return SendOutcome.Submitted(duplicate = duplicate)
    }

    /**
     * Saves (or with [discard] = true, discards) the server Drafts copy.
     * [replacesUid] / [replacesUidValidity] are the UIDPLUS coordinates of
     * the prior save, passed both-or-neither.
     */
    suspend fun saveDraft(
        fields: ComposeFields,
        replacesUid: Long? = null,
        replacesUidValidity: Long? = null,
        discard: Boolean = false,
    ): SaveDraftResult {
        val body =
            JsonObject(
                bodyJson.encodeToJsonElement(fields).jsonObject +
                    buildJsonObject {
                        put("host", host)
                        put("op", if (discard) "discard" else "save")
                        replacesUid?.let { put("replaces_uid", it) }
                        replacesUidValidity?.let { put("replaces_uidvalidity", it) }
                    },
            )
        return decode(call(HttpMethod.Put, "save_draft", body = body))
    }

    // ---------------------------------------------------------- attachments

    /**
     * Presigned S3 PUT grants for outbound attachments, one per file in
     * order. API Gateway caps a proxy request at 10 MB, so attachment
     * bytes bypass `/send` entirely: PUT each file to its grant URL, then
     * reference the returned key in `ComposeFields.attachments`. Grants
     * expire in about two minutes — upload promptly.
     */
    suspend fun requestUploadUrls(files: List<Pair<String, String>>): List<UploadGrant> {
        if (files.isEmpty()) {
            return emptyList()
        }
        val body =
            buildJsonObject {
                put("host", host)
                put(
                    "files",
                    buildJsonArray {
                        files.forEach { (filename, mimeType) ->
                            add(
                                buildJsonObject {
                                    put("filename", filename)
                                    put("mime_type", mimeType)
                                },
                            )
                        }
                    },
                )
            }
        return decode<UploadGrantList>(call(HttpMethod.Put, "upload_url", body = body)).uploads
    }

    /**
     * Stages [files] in batches and returns every grant, in order (#1424).
     * `/upload_url` mints at most [MAX_FILES_PER_REQUEST] grants per call,
     * so handing it a whole bundle turns a limit on the shape of one request
     * into a limit on what a message may carry. Each batch is also minted
     * immediately before its own uploads, which keeps every grant inside the
     * endpoint's ~2 minute expiry — a single up-front mint starts a clock the
     * last upload has to finish inside.
     *
     * [bytesFor] supplies a file's bytes at upload time, by its index into
     * [files], so the caller decides where they are read from.
     */
    suspend fun stageUploads(
        files: List<Pair<String, String>>,
        bytesFor: (Int) -> ByteArray,
    ): List<UploadGrant> {
        val staged = mutableListOf<UploadGrant>()
        files.chunked(MAX_FILES_PER_REQUEST).forEach { batch ->
            val grants = requestUploadUrls(batch)
            if (grants.size != batch.size) {
                throw CabalmailException.ProtocolError("Upload grant count mismatch")
            }
            val offset = staged.size
            grants.forEachIndexed { index, grant ->
                uploadToGrant(grant.url, files[offset + index].second, bytesFor(offset + index))
            }
            staged += grants
        }
        return staged
    }

    /**
     * PUTs [bytes] to a presigned grant URL. No Authorization header — the
     * URL carries its own signature — and the exact Content-Type the grant
     * was requested with.
     */
    suspend fun uploadToGrant(
        url: String,
        mimeType: String,
        bytes: ByteArray,
    ) {
        val response =
            httpClient.put(url) {
                contentType(ContentType.parse(mimeType.ifBlank { "application/octet-stream" }))
                setBody(bytes)
            }
        if (!response.status.isSuccess()) {
            throw CabalmailException.ApiError(
                httpStatus = response.status.value,
                message = "Attachment upload failed (${response.status.value})",
            )
        }
    }

    // -------------------------------------------------------- administration
    //
    // Admin only: the server answers anyone outside the `admin` group with
    // HTTP 403 (an [CabalmailException.ApiError]), which the caller treats as
    // the authority whatever [com.cabalmail.kit.auth.isAdmin] said
    // (`docs/auth.md`).

    /** Every user in the pool, from `/list_users`. */
    suspend fun listUsers(): List<PoolUser> = decode<UsersReply>(call(HttpMethod.Get, "list_users")).users

    /** Confirms a pending sign-up (`/confirm_user`). */
    suspend fun confirmUser(username: String) {
        call(HttpMethod.Put, "confirm_user", body = buildJsonObject { put("username", username) })
    }

    /** Lets a disabled user sign in again (`/enable_user`). */
    suspend fun enableUser(username: String) {
        call(HttpMethod.Put, "enable_user", body = buildJsonObject { put("username", username) })
    }

    /** Stops a user signing in (`/disable_user`). */
    suspend fun disableUser(username: String) {
        call(HttpMethod.Put, "disable_user", body = buildJsonObject { put("username", username) })
    }

    /**
     * Deletes a user and their domain grants (`/delete_user`). The server
     * refuses the caller's own account with a 400.
     */
    suspend fun deleteUser(username: String) {
        call(HttpMethod.Delete, "delete_user", body = buildJsonObject { put("username", username) })
    }

    /** The whole domain allow list, from `/list_user_domain_access`. */
    suspend fun listUserDomainAccess(): List<DomainAllowance> =
        decode<AllowancesReply>(call(HttpMethod.Get, "list_user_domain_access")).allowances

    /**
     * Grants ([allowed]) or revokes [user]'s access to create addresses on
     * [domain], via `/set_user_domain_access`. `allowed` must reach the
     * Lambda as a JSON boolean, which it refuses otherwise.
     */
    suspend fun setUserDomainAccess(
        user: String,
        domain: String,
        allowed: Boolean,
    ) {
        call(
            HttpMethod.Put,
            "set_user_domain_access",
            body =
                buildJsonObject {
                    put("user", user)
                    put("domain", domain)
                    put("allowed", allowed)
                },
        )
    }

    // ------------------------------------------------------------ mail rules

    /**
     * The caller's whole ordered rule set. A user with no rules reads as
     * `{rules: [], version: 0}` — never an error. The Lambda reads
     * consistently, so a reload right after a
     * [CabalmailException.RuleSetConflict] sees the winning write.
     */
    suspend fun getRules(): RuleSet = decode(call(HttpMethod.Get, "get_rules"))

    /**
     * Replaces the caller's whole rule set (list order is precedence).
     * [expectedVersion] carries optimistic concurrency: a stale writer gets
     * HTTP 409, surfaced as [CabalmailException.RuleSetConflict] so the UI
     * offers a reload instead of interleaving two devices' orderings.
     * Returns the canonicalized set (server-assigned ids, invalid forwards
     * stripped) and the new version. The 200 body's extra `stripped` /
     * `warnings` keys are ignored: `RulesValidator` flags bad forwards
     * before the PUT, and the folder warning fires for every folder target
     * on every save, so it isn't actionable.
     *
     * [feedRules] is the feed list to store, or null to leave the stored
     * one alone: the server reads a request with no `feedRules` key that
     * way, and null leaves the key off, so the request is the one a build
     * from before feed rules sends. An empty list clears the stored one.
     * `rules` is required either way, so a feed edit sends both lists.
     */
    suspend fun setRules(
        rules: List<Rule>,
        expectedVersion: Int,
        feedRules: List<FeedRule>? = null,
    ): RuleSet {
        val body =
            buildJsonObject {
                put("rules", bodyJson.encodeToJsonElement(rules))
                if (feedRules != null) {
                    put("feedRules", bodyJson.encodeToJsonElement(feedRules))
                }
                put("expectedVersion", expectedVersion)
            }
        val text =
            try {
                call(HttpMethod.Put, "set_rules", body = body)
            } catch (exception: CabalmailException.ApiError) {
                if (exception.httpStatus == 409) {
                    throw CabalmailException.RuleSetConflict()
                }
                throw exception
            }
        return decode(text)
    }

    // ------------------------------------------- preferences and nav state

    /**
     * The account's settings row with its version. A reply that does not
     * decode throws: read as an empty row it would be taken for the
     * account's settings.
     */
    suspend fun getPreferences(): Preferences = decode(call(HttpMethod.Get, "get_preferences"))

    /**
     * Sends only the non-null fields; the server merges per key, so a key
     * that is not sent keeps its value. With [expectedVersion] the write
     * lands only if the row is still at that version; otherwise nothing is
     * written and the answer is [PreferencesSaveResult.Stale] with the row
     * as it is (`docs/settings-sync.md`).
     */
    suspend fun setPreferences(
        update: PreferencesUpdate,
        expectedVersion: Int? = null,
    ): PreferencesSaveResult {
        val fields = bodyJson.encodeToJsonElement(update).jsonObject
        val body =
            if (expectedVersion == null) {
                fields
            } else {
                JsonObject(fields + buildJsonObject { put("expectedVersion", expectedVersion) })
            }
        val reply = reply(HttpMethod.Put, "set_preferences", body = body, alsoTaken = HttpStatusCode.Conflict.value)
        if (reply.status == HttpStatusCode.Conflict.value) {
            return PreferencesSaveResult.Stale(decode(reply.text))
        }
        // A server that predates the version answers none.
        val answered =
            runCatching {
                json
                    .parseToJsonElement(reply.text)
                    .jsonObject["version"]
                    ?.jsonPrimitive
                    ?.int
            }
        return PreferencesSaveResult.Saved(answered.getOrNull())
    }

    /** The stored resume cursor, or null when none has been saved. */
    suspend fun getNavState(): NavState? {
        val state = decode<NavState>(call(HttpMethod.Get, "get_nav_state"))
        // A mail cursor names a folder, a feed cursor an item; `{}` is none.
        return state.takeIf { it.folder != null || it.isFeed }
    }

    /** Replaces the stored cursor; `updated_at` is stamped server-side. */
    suspend fun setNavState(state: NavState): NavState {
        val body =
            JsonObject(
                bodyJson.encodeToJsonElement(state.copy(updatedAt = null)).jsonObject,
            )
        return decode(call(HttpMethod.Put, "set_nav_state", body = body))
    }

    // --------------------------------------------------------- agent access

    /*
     * The Agents settings screen (`docs/1.x/agent-access-settings-plan.md`,
     * `docs/agent-access.md`): the per-user switch for the MCP server, the
     * agents that can reach the mailbox, and minting a token for a new one.
     * The siblings of the Apple kit's `URLSessionApiClient+Agents.swift`.
     */

    /** The switch and every agent, newest first, removed and expired ones included. */
    suspend fun getAgentAccess(): AgentAccessSettings =
        decode<AgentAccessWire>(call(HttpMethod.Get, "get_agent_access")).toSettings()

    /** Turns agent access on or off. Off pauses every agent; none is removed. */
    suspend fun setAgentAccess(enabled: Boolean) {
        call(HttpMethod.Post, "set_agent_access", body = buildJsonObject { put("enabled", enabled) })
    }

    /**
     * Renames a live agent, changes its access or its folders (`/`-delimited),
     * or any of these; answers the agent as it now stands.
     */
    suspend fun updateAgent(
        agentId: String,
        label: String? = null,
        access: AgentAccessLevel? = null,
        folders: List<String>? = null,
    ): Agent {
        val body =
            buildJsonObject {
                put("agent_id", agentId)
                label?.let { put("label", it) }
                access?.let { put("access", it.wireValue) }
                folders?.let { list -> put("folders", JsonArray(list.map { JsonPrimitive(it) })) }
            }
        return decode<AgentWire>(call(HttpMethod.Post, "update_agent", body = body)).toAgent()
            ?: throw CabalmailException.DecodingError("Missing agent in response")
    }

    /** Removes an agent. The server keeps the record, so it lists as removed. */
    suspend fun revokeAgent(agentId: String) {
        call(HttpMethod.Post, "revoke_agent", body = buildJsonObject { put("agent_id", agentId) })
    }

    /** Mints a token for a new agent. The token is in this reply and nowhere else. */
    suspend fun mintAgentToken(
        label: String,
        access: AgentAccessLevel,
        expiresInDays: Int,
    ): MintedAgentToken {
        val body =
            buildJsonObject {
                put("label", label)
                put("access", access.wireValue)
                put("expires_in_days", expiresInDays)
            }
        val wire = decode<AgentWire>(call(HttpMethod.Post, "new_agent_grant", body = body))
        val agent = wire.toAgent()
        val token = wire.token?.takeIf { it.isNotEmpty() }
        if (agent == null || token == null) {
            throw CabalmailException.DecodingError("Missing token in response")
        }
        return MintedAgentToken(agent = agent, token = token, mcpUrl = wire.mcpUrl?.takeIf { it.isNotEmpty() })
    }

    // ----------------------------------------------------------------- push

    /**
     * Registers (upserts) this device's FCM registration token for the
     * signed-in user. Idempotent — call it on every launch and again on
     * token rotation. [deviceToken] is case-significant: never normalize
     * it.
     *
     * [enabledFolders] is the per-device folder opt-in, wire semantics
     * verbatim: null omits the key (the server preserves the row's
     * existing selection), an empty list resets to the INBOX-only
     * default, `["*"]` means every folder, anything else is exact
     * membership.
     */
    suspend fun pushRegister(
        deviceToken: String,
        bundleId: String,
        appVersion: String,
        locale: String,
        enabledFolders: List<String>? = null,
    ) {
        call(
            HttpMethod.Post,
            "push_register",
            body =
                buildJsonObject {
                    put("device_token", deviceToken)
                    put("bundle_id", bundleId)
                    put("platform", "android")
                    put("app_version", appVersion)
                    put("locale", locale)
                    enabledFolders?.let { folders ->
                        put("enabled_folders", buildJsonArray { folders.forEach { add(it) } })
                    }
                },
        )
    }

    /**
     * Removes this device's token row (sign-out, or notifications turned
     * off). The dispatcher also prunes rows the push service rejects, so
     * this is the polite path, not the only one.
     */
    suspend fun pushDeregister(deviceToken: String) {
        call(
            HttpMethod.Post,
            "push_deregister",
            body = buildJsonObject { put("device_token", deviceToken) },
        )
    }

    /**
     * Enriches a content-free wake signal with sender/subject/snippet.
     * [msgId] is authoritative when present; [uid] is a best-effort hint
     * (procmail enqueues before Dovecot assigns the UID). 404 = the
     * message is gone; 503 = a planned IMAP roll — callers degrade to the
     * generic alert either way.
     */
    suspend fun pushEnvelope(
        folder: String,
        uid: Long?,
        msgId: String?,
    ): PushEnvelope =
        decode(
            call(
                HttpMethod.Post,
                "push_envelope",
                body =
                    buildJsonObject {
                        put("folder", folder)
                        uid?.takeIf { it > 0 }?.let { put("uid", it) }
                        msgId?.takeIf { it.isNotBlank() }?.let { put("msg_id", it) }
                    },
            ),
        )

    companion object {
        /** Mirrors `MAX_FILES_PER_REQUEST` in `lambda/api/upload_url/function.py`. */
        const val MAX_FILES_PER_REQUEST = 32
    }

    // ------------------------------------------------------------------ rss

    // The RSS reader API (`docs/rss.md`), as [RssClient]. Reads are GETs
    // with query parameters, writes carry JSON bodies, and every error is
    // the `{"Error", "code"}` envelope, whose code rides on
    // [CabalmailException.ApiError.code].

    override suspend fun listSubscriptions(): RssCatalog = decodeRss(call(HttpMethod.Get, "rss_list_subscriptions"))

    override suspend fun subscribe(
        url: String,
        folderId: String?,
    ): RssSubscribeResult =
        decodeRss(
            call(
                HttpMethod.Post,
                "rss_subscribe",
                body =
                    buildJsonObject {
                        put("url", url)
                        if (!folderId.isNullOrEmpty()) put("folder_id", folderId)
                    },
            ),
        )

    override suspend fun unsubscribe(subscriptionId: String): RssUnsubscribeResult =
        decodeRss(
            call(HttpMethod.Post, "rss_unsubscribe", body = buildJsonObject { put("subscription_id", subscriptionId) }),
        )

    /** Sends `subscription_id` plus only the fields the update sets. */
    override suspend fun updateSubscription(
        subscriptionId: String,
        update: RssSubscriptionUpdate,
    ): RssSubscription {
        val body =
            buildJsonObject {
                put("subscription_id", subscriptionId)
                update.customTitle?.let { put("custom_title", it) }
                update.folderId?.let { put("folder_id", it) }
                update.orderingMode?.let { put("ordering_mode", it.wire) }
                update.defaultOpenMode?.let { put("default_open_mode", it.wire) }
                update.defaultStyling?.let { put("default_styling", it.wire) }
                update.defaultRemoteContent?.let { put("default_remote_content", it.wire) }
                update.defaultFilter?.let { put("default_filter", it.wire) }
                update.notificationsEnabled?.let { put("notifications_enabled", it) }
            }
        return decodeRss<RssSubscriptionEnvelope>(call(HttpMethod.Put, "rss_update_subscription", body = body))
            .subscription
    }

    override suspend fun newRssFolder(
        name: String,
        parentFolderId: String?,
        displayOrder: Int?,
    ): RssFolder =
        decodeRss<RssFolderEnvelope>(
            call(
                HttpMethod.Post,
                "rss_new_folder",
                body =
                    buildJsonObject {
                        put("name", name)
                        if (!parentFolderId.isNullOrEmpty()) put("parent_folder_id", parentFolderId)
                        displayOrder?.let { put("display_order", it) }
                    },
            ),
        ).folder

    override suspend fun updateRssFolder(
        folderId: String,
        update: RssFolderUpdate,
    ): RssFolder {
        val body =
            buildJsonObject {
                put("folder_id", folderId)
                update.name?.let { put("name", it) }
                update.parentFolderId?.let { put("parent_folder_id", it) }
                update.displayOrder?.let { put("display_order", it) }
                update.defaultFilter?.let { put("default_filter", it.wire) }
            }
        return decodeRss<RssFolderEnvelope>(call(HttpMethod.Put, "rss_update_folder", body = body)).folder
    }

    override suspend fun deleteRssFolder(folderId: String): RssFolderDeleteResult =
        decodeRss(call(HttpMethod.Post, "rss_delete_folder", body = buildJsonObject { put("folder_id", folderId) }))

    /** The merged listing: scope (none for all feeds), filter, order, limit, and the page cursor when there is one. */
    override suspend fun listItems(
        scope: RssItemScope,
        filter: RssItemFilter,
        order: RssItemOrder,
        limit: Int,
        cursor: String?,
    ): RssItemsPage {
        val query = mutableMapOf<String, String>()
        when (scope) {
            RssItemScope.All -> Unit
            is RssItemScope.Folder -> query["folder_id"] = scope.folderId
            is RssItemScope.Subscription -> query["subscription_id"] = scope.subscriptionId
        }
        query["filter"] = filter.wire
        query["order"] = order.wire
        query["limit"] = limit.toString()
        if (!cursor.isNullOrEmpty()) query["cursor"] = cursor
        return decodeRss(call(HttpMethod.Get, "rss_list_items", query = query))
    }

    /** The since-sync form; `since` is always sent, empty for the first pull. */
    override suspend fun syncItems(
        subscriptionId: String,
        since: String,
        limit: Int,
    ): RssSyncPage =
        decodeRss(
            call(
                HttpMethod.Get,
                "rss_list_items",
                query = mapOf("subscription_id" to subscriptionId, "since" to since, "limit" to limit.toString()),
            ),
        )

    /** The state-sync form; `state_since` is always sent, empty for the first pull. */
    override suspend fun syncItemStates(
        subscriptionId: String,
        since: String,
        limit: Int,
    ): RssStateSyncPage =
        decodeRss(
            call(
                HttpMethod.Get,
                "rss_list_items",
                query = mapOf("subscription_id" to subscriptionId, "state_since" to since, "limit" to limit.toString()),
            ),
        )

    override suspend fun getItem(
        feedId: String,
        sortKey: String,
    ): RssItem =
        decodeRss<RssItemEnvelope>(
            call(HttpMethod.Get, "rss_get_item", query = mapOf("feed_id" to feedId, "sort_key" to sortKey)),
        ).item

    /**
     * A null mark is omitted from the entry, and so is an empty flag list;
     * the server leaves what an entry does not name alone. A call the
     * server refuses for a flag it adds is thrown as [RssFlagRefusal].
     */
    override suspend fun setItemState(changes: List<RssItemStateChange>): Int {
        val body =
            buildJsonObject {
                put(
                    "items",
                    buildJsonArray {
                        changes.forEach { change ->
                            add(
                                buildJsonObject {
                                    put("feed_id", change.feedId)
                                    put("sort_key", change.sortKey)
                                    change.isRead?.let { put("is_read", it) }
                                    change.isFavorite?.let { put("is_favorite", it) }
                                    putSlots("add_flags", change.addFlags)
                                    putSlots("remove_flags", change.removeFlags)
                                },
                            )
                        }
                    },
                )
            }
        val text =
            try {
                call(HttpMethod.Post, "rss_set_item_state", body = body)
            } catch (refusal: CabalmailException.ApiError) {
                if (refusal.code != RssFlagRefusal.CODE) throw refusal
                throw RssFlagRefusal(refusal.flags.toSet(), refusal.message.orEmpty())
            }
        return json
            .parseToJsonElement(text)
            .jsonObject["updated"]
            ?.jsonPrimitive
            ?.int ?: 0
    }

    override suspend fun markAllRead(scope: RssItemScope): RssMarkAllReadResult =
        decodeRss(
            call(
                HttpMethod.Post,
                "rss_mark_all_read",
                body =
                    buildJsonObject {
                        when (scope) {
                            RssItemScope.All -> Unit
                            is RssItemScope.Folder -> put("folder_id", scope.folderId)
                            is RssItemScope.Subscription -> put("subscription_id", scope.subscriptionId)
                        }
                    },
            ),
        )

    override suspend fun importOpml(
        opml: String,
        folderId: String?,
    ): RssOpmlImportResult =
        decodeRss(
            call(
                HttpMethod.Post,
                "rss_opml_import",
                body =
                    buildJsonObject {
                        put("opml", opml)
                        if (!folderId.isNullOrEmpty()) put("folder_id", folderId)
                    },
            ),
        )

    override suspend fun exportOpml(): RssOpmlExport = decodeRss(call(HttpMethod.Get, "rss_opml_export"))

    @kotlinx.serialization.Serializable
    private data class RssSubscriptionEnvelope(
        val subscription: RssSubscription,
    )

    @kotlinx.serialization.Serializable
    private data class RssFolderEnvelope(
        val folder: RssFolder,
    )

    @kotlinx.serialization.Serializable
    private data class RssItemEnvelope(
        val item: RssItem,
    )
}
