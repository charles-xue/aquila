package ai.vuilabs.luna.community.net

import java.util.Base64

data class ProviderInfo(
    val id: String,
    val ready: Boolean,
) {
    val label: String
        get() = when (id) {
            "demo" -> "Simulation"
            "luna" -> "Luna"
            "openai" -> "OpenAI Realtime"
            "gemini" -> "Gemini Live"
            "aliyun" -> "Qwen LiveTranslate"
            else -> id
        }
}

data class WorkspaceConfig(
    val community: Boolean,
    val eventSchemaVersion: Int,
    val defaultProvider: String,
    val providers: List<ProviderInfo>,
    val consumerSourceLanguages: List<String>,
    val consumerTargetLanguages: List<String>,
) {
    val readyProviders: List<ProviderInfo>
        get() = providers.filter { it.ready }

    fun preferredProviderId(): String {
        val ready = readyProviders
        return ready.firstOrNull { it.id == defaultProvider }?.id
            ?: ready.firstOrNull()?.id
            ?: ""
    }

    fun initialLanguagePair(): Pair<String, String> {
        val source = consumerSourceLanguages.firstOrNull().orEmpty()
        val target = consumerTargetLanguages.firstOrNull { it != source }.orEmpty()
        return source to target
    }
}

data class StreamTicket(
    val sessionId: String,
    val provider: String,
    val ticket: String,
    val eventSchemaVersion: Int,
)

data class StreamEvent(
    val type: String,
    val state: String? = null,
    val text: String? = null,
    val audioBase64: String? = null,
    val sampleRate: Int? = null,
    val error: String? = null,
) {
    fun decodeAudioBytes(): ByteArray? = audioBase64?.let { Base64.getDecoder().decode(it) }
}

sealed class CommunityException(message: String) : Exception(message) {
    class InvalidAddress :
        CommunityException("Enter an HTTPS workspace URL, or http://10.0.2.2:8088 / http://localhost:8088 for local self-hosting.")

    class IncompatibleServer :
        CommunityException("This server does not support the Luna community protocol (schema v1).")

    class InvalidResponse :
        CommunityException("The workspace returned an unexpected response.")

    class ServerError(message: String) : CommunityException(message)
}

sealed interface CaptionEffect {
    data object None : CaptionEffect
    data class PlayAudio(val pcm16: ByteArray, val sampleRate: Int) : CaptionEffect
    data object Finished : CaptionEffect
    data class Failed(val message: String) : CaptionEffect
}

data class CaptionState(
    val original: String = "",
    val translation: String = "",
    val audioSampleRate: Int? = null,
    val receivedAudioChunks: Int = 0,
) {
    fun apply(event: StreamEvent): Pair<CaptionState, CaptionEffect> {
        return when (event.type) {
            "source_done", "source_update" ->
                copy(original = event.text ?: original) to CaptionEffect.None

            "translation_done", "translation_update" ->
                copy(translation = event.text ?: translation) to CaptionEffect.None

            "translation_delta" ->
                copy(translation = translation + (event.text ?: "")) to CaptionEffect.None

            "audio_config" ->
                copy(audioSampleRate = event.sampleRate) to CaptionEffect.None

            "audio" -> {
                val pcm = event.decodeAudioBytes()
                val rate = audioSampleRate
                if (pcm == null || rate == null || rate <= 0) {
                    throw CommunityException.InvalidResponse()
                }
                copy(receivedAudioChunks = receivedAudioChunks + 1) to CaptionEffect.PlayAudio(pcm, rate)
            }

            "state" ->
                if (event.state == "finished") this to CaptionEffect.Finished else this to CaptionEffect.None

            "error" ->
                this to CaptionEffect.Failed(event.error ?: "Session error")

            else ->
                this to CaptionEffect.None
        }
    }
}
