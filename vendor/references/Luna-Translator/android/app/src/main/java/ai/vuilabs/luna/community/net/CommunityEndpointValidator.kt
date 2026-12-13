package ai.vuilabs.luna.community.net

import java.net.URI

object CommunityEndpointValidator {
    private val localCleartextHosts = setOf("localhost", "127.0.0.1", "::1", "10.0.2.2")

    /**
     * Validates a self-hosted workspace URL.
     * - Remote hosts must use `https://`.
     * - `http://` is permitted exclusively for local loopback and Android Emulator host (`10.0.2.2`).
     * - Embedded userinfo, query parameters, and fragments are rejected.
     */
    fun validate(rawAddress: String): URI {
        val trimmed = rawAddress.trim().trimEnd('/')
        if (trimmed.isEmpty()) throw CommunityException.InvalidAddress()
        val uri = try {
            URI(trimmed)
        } catch (_: Exception) {
            throw CommunityException.InvalidAddress()
        }
        val scheme = uri.scheme?.lowercase() ?: throw CommunityException.InvalidAddress()
        val host = uri.host?.lowercase()?.trim('[', ']') ?: throw CommunityException.InvalidAddress()
        if (host.isEmpty() || uri.rawUserInfo != null || uri.rawQuery != null || uri.rawFragment != null) {
            throw CommunityException.InvalidAddress()
        }
        val allowed = scheme == "https" || (scheme == "http" && host in localCleartextHosts)
        if (!allowed) throw CommunityException.InvalidAddress()
        return uri
    }

    fun webSocketUrl(base: URI): String {
        val wsScheme = if (base.scheme.equals("https", ignoreCase = true)) "wss" else "ws"
        val basePath = base.rawPath?.trimEnd('/').orEmpty()
        val portPart = if (base.port > 0) ":${base.port}" else ""
        return "$wsScheme://${base.host}$portPart$basePath/ws/translate"
    }

    fun httpUrl(base: URI, path: String): String {
        val cleanPath = path.trimStart('/')
        val basePath = base.rawPath?.trimEnd('/').orEmpty()
        val portPart = if (base.port > 0) ":${base.port}" else ""
        return "${base.scheme}://${base.host}$portPart$basePath/$cleanPath"
    }
}
