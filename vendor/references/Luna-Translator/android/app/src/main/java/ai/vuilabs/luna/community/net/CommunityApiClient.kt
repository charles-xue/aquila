package ai.vuilabs.luna.community.net

import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import java.net.URI
import java.util.concurrent.TimeUnit

class CommunityApiClient(rawAddress: String) {
    val baseUri: URI = CommunityEndpointValidator.validate(rawAddress)

    private val client: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(12, TimeUnit.SECONDS)
        .readTimeout(0, TimeUnit.SECONDS) // streaming WebSocket
        .writeTimeout(15, TimeUnit.SECONDS)
        .followRedirects(false)
        .followSslRedirects(false)
        .build()

    fun close() {
        client.dispatcher.cancelAll()
        client.connectionPool.evictAll()
    }

    fun connect(password: String): Pair<WorkspaceConfig, String> {
        val configMap = requestJson("api/config")
        val config = parseWorkspaceConfig(configMap)
        if (!config.community || config.eventSchemaVersion != 1) {
            throw CommunityException.IncompatibleServer()
        }
        val loginMap = requestJson("api/community/login", body = mapOf("password" to password))
        val token = loginMap["accessToken"] as? String
            ?: throw CommunityException.InvalidResponse()
        return config to token
    }

    fun prepareStream(provider: String, accessToken: String): StreamTicket {
        val map = requestJson(
            path = "api/consumer/ws/session",
            body = mapOf("provider" to provider),
            bearerToken = accessToken,
        )
        val ticket = parseStreamTicket(map)
        if (ticket.eventSchemaVersion != 1 || ticket.provider != provider) {
            throw CommunityException.IncompatibleServer()
        }
        return ticket
    }

    fun openStream(listener: WebSocketListener): WebSocket {
        val req = Request.Builder()
            .url(CommunityEndpointValidator.webSocketUrl(baseUri))
            .build()
        return client.newWebSocket(req, listener)
    }

    private fun requestJson(
        path: String,
        body: Map<String, Any?>? = null,
        bearerToken: String? = null,
    ): Map<String, Any?> {
        val builder = Request.Builder()
            .url(CommunityEndpointValidator.httpUrl(baseUri, path))
            .header("Accept", "application/json")
        if (bearerToken != null) {
            builder.header("Authorization", "Bearer $bearerToken")
        }
        if (body != null) {
            val payload = MiniJson.stringifyObject(body)
            builder.post(payload.toRequestBody(JSON_MEDIA_TYPE))
        }
        client.newCall(builder.build()).execute().use { resp ->
            val raw = resp.body?.string().orEmpty()
            val parsed = try {
                if (raw.isNotBlank()) MiniJson.parse(raw) as? Map<String, Any?> else null
            } catch (_: Exception) {
                null
            }
            if (!resp.isSuccessful) {
                val msg = parsed?.get("error") as? String
                if (!msg.isNullOrBlank()) throw CommunityException.ServerError(msg)
                throw CommunityException.InvalidResponse()
            }
            return parsed ?: throw CommunityException.InvalidResponse()
        }
    }

    companion object {
        private val JSON_MEDIA_TYPE = "application/json; charset=utf-8".toMediaType()

        @Suppress("UNCHECKED_CAST")
        fun parseWorkspaceConfig(map: Map<String, Any?>): WorkspaceConfig {
            val providersRaw = map["providers"] as? List<*> ?: emptyList<Any?>()
            val providers = providersRaw.mapNotNull { entry ->
                val obj = entry as? Map<String, Any?> ?: return@mapNotNull null
                val id = obj["id"] as? String ?: return@mapNotNull null
                val ready = obj["ready"] as? Boolean ?: false
                ProviderInfo(id = id, ready = ready)
            }
            val sources = (map["consumerSourceLanguages"] as? List<*>).orEmpty().mapNotNull { it as? String }
            val targets = (map["consumerTargetLanguages"] as? List<*>).orEmpty().mapNotNull { it as? String }
            return WorkspaceConfig(
                community = map["community"] as? Boolean ?: false,
                eventSchemaVersion = (map["eventSchemaVersion"] as? Number)?.toInt() ?: 0,
                defaultProvider = map["defaultProvider"] as? String ?: "",
                providers = providers,
                consumerSourceLanguages = sources,
                consumerTargetLanguages = targets,
            )
        }

        fun parseStreamTicket(map: Map<String, Any?>): StreamTicket {
            val sessionId = map["sessionId"] as? String ?: throw CommunityException.InvalidResponse()
            val provider = map["provider"] as? String ?: throw CommunityException.InvalidResponse()
            val ticket = map["ticket"] as? String ?: throw CommunityException.InvalidResponse()
            val schema = (map["eventSchemaVersion"] as? Number)?.toInt() ?: 0
            return StreamTicket(
                sessionId = sessionId,
                provider = provider,
                ticket = ticket,
                eventSchemaVersion = schema,
            )
        }

        @Suppress("UNCHECKED_CAST")
        fun parseStreamEvent(rawJson: String): StreamEvent {
            val map = MiniJson.parse(rawJson) as? Map<String, Any?>
                ?: throw CommunityException.InvalidResponse()
            val type = map["type"] as? String ?: throw CommunityException.InvalidResponse()
            return StreamEvent(
                type = type,
                state = map["state"] as? String,
                text = map["text"] as? String,
                audioBase64 = map["audio"] as? String,
                sampleRate = (map["sampleRate"] as? Number)?.toInt(),
                error = map["error"] as? String,
            )
        }

        fun encodeStartFrame(
            ticket: StreamTicket,
            sourceLanguage: String,
            targetLanguage: String,
        ): String = MiniJson.stringifyObject(
            mapOf(
                "type" to "start",
                "sessionId" to ticket.sessionId,
                "ticket" to ticket.ticket,
                "provider" to ticket.provider,
                "sourceLanguage" to sourceLanguage,
                "targetLanguages" to listOf(targetLanguage),
            )
        )

        fun encodeStopFrame(): String = MiniJson.stringifyObject(mapOf("type" to "stop"))
    }
}
