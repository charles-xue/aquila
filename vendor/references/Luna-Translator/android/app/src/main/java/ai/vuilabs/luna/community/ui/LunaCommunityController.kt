package ai.vuilabs.luna.community.ui

import ai.vuilabs.luna.community.audio.AndroidAudioBridge
import ai.vuilabs.luna.community.audio.InterpretingForegroundService
import ai.vuilabs.luna.community.net.CaptionEffect
import ai.vuilabs.luna.community.net.CaptionState
import ai.vuilabs.luna.community.net.CommunityApiClient
import ai.vuilabs.luna.community.net.WorkspaceConfig
import android.content.Context
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString.Companion.toByteString

enum class WorkspacePhase {
    DISCONNECTED, CONNECTING, READY, STARTING, STREAMING, FINISHING
}

data class LunaUiState(
    val address: String = "http://10.0.2.2:8088",
    val password: String = "",
    val phase: WorkspacePhase = WorkspacePhase.DISCONNECTED,
    val config: WorkspaceConfig? = null,
    val provider: String = "",
    val source: String = "zh",
    val target: String = "en",
    val muted: Boolean = false,
    val runningSample: Boolean = false,
    val finished: Boolean = false,
    val captions: CaptionState = CaptionState(),
    val error: String? = null,
) {
    val busy: Boolean
        get() = phase == WorkspacePhase.STARTING || phase == WorkspacePhase.STREAMING || phase == WorkspacePhase.FINISHING

    val canStart: Boolean
        get() = phase == WorkspacePhase.READY && provider.isNotEmpty() && source != target
}

class LunaCommunityController(private val appContext: Context) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val _state = MutableStateFlow(LunaUiState())
    val state: StateFlow<LunaUiState> = _state.asStateFlow()

    private var api: CommunityApiClient? = null
    private var accessToken: String? = null
    private var activeSocket: WebSocket? = null
    private var audioBridge: AndroidAudioBridge? = null
    private var sessionJob: Job? = null

    fun setAddress(value: String) = _state.update { it.copy(address = value) }
    fun setPassword(value: String) = _state.update { it.copy(password = value) }
    fun setProvider(value: String) = _state.update { it.copy(provider = value) }

    fun setSource(value: String) = _state.update { current ->
        val nextTarget = if (current.target == value) {
            current.config?.consumerTargetLanguages?.firstOrNull { it != value }.orEmpty()
        } else {
            current.target
        }
        current.copy(source = value, target = nextTarget)
    }

    fun setTarget(value: String) = _state.update { it.copy(target = value) }

    fun toggleMute() {
        val next = !_state.value.muted
        _state.update { it.copy(muted = next) }
        audioBridge?.setMuted(next)
    }

    fun connect() {
        val current = _state.value
        if (current.phase != WorkspacePhase.DISCONNECTED) return
        _state.update { it.copy(phase = WorkspacePhase.CONNECTING, error = null) }
        scope.launch {
            try {
                val client = CommunityApiClient(current.address)
                val (config, token) = try {
                    client.connect(current.password)
                } catch (e: Throwable) {
                    client.close()
                    throw e
                }
                api = client
                accessToken = token
                val (src, tgt) = config.initialLanguagePair()
                _state.update {
                    it.copy(
                        phase = WorkspacePhase.READY,
                        config = config,
                        provider = config.preferredProviderId(),
                        source = src,
                        target = tgt,
                        password = "",
                        error = null,
                    )
                }
            } catch (e: Throwable) {
                _state.update {
                    it.copy(
                        phase = WorkspacePhase.DISCONNECTED,
                        error = e.message ?: "Failed to connect workspace",
                    )
                }
            }
        }
    }

    fun disconnect() {
        if (_state.value.busy) return
        api?.close()
        api = null
        accessToken = null
        _state.update {
            it.copy(
                phase = WorkspacePhase.DISCONNECTED,
                config = null,
                captions = CaptionState(),
                finished = false,
                error = null,
            )
        }
    }

    fun start(sample: Boolean) {
        val current = _state.value
        val client = api ?: return
        val token = accessToken ?: return
        if (!current.canStart) return
        if (sample && current.provider != "demo") return

        _state.update {
            it.copy(
                phase = WorkspacePhase.STARTING,
                runningSample = sample,
                finished = false,
                captions = CaptionState(),
                error = null,
            )
        }

        sessionJob = scope.launch {
            try {
                val ticket = client.prepareStream(current.provider, token)
                val bridge = AndroidAudioBridge().also {
                    it.setMuted(_state.value.muted)
                    it.startPlayback()
                }
                audioBridge = bridge
                if (!sample) {
                    runCatching { InterpretingForegroundService.start(appContext) }
                }

                val listener = object : WebSocketListener() {
                    private var started = false

                    override fun onOpen(webSocket: WebSocket, response: Response) {
                        webSocket.send(
                            CommunityApiClient.encodeStartFrame(
                                ticket = ticket,
                                sourceLanguage = current.source,
                                targetLanguage = current.target,
                            )
                        )
                    }

                    override fun onMessage(webSocket: WebSocket, text: String) {
                        try {
                            val event = CommunityApiClient.parseStreamEvent(text)
                            if (!started) {
                                if (event.type == "error") {
                                    failSession(event.error ?: "Session start failed")
                                    return
                                }
                                if (event.type == "session_started") {
                                    started = true
                                    _state.update { it.copy(phase = WorkspacePhase.STREAMING) }
                                    if (sample) {
                                        sendSimulationChunks(webSocket)
                                    } else {
                                        bridge.startCapture(
                                            onFrame = { frame ->
                                                webSocket.send(frame.toByteString(0, frame.size))
                                            },
                                            onError = { err ->
                                                failSession(err.message ?: "Microphone capture error")
                                            },
                                        )
                                    }
                                    return
                                }
                            }
                            val (nextCaptions, effect) = _state.value.captions.apply(event)
                            _state.update { it.copy(captions = nextCaptions) }
                            when (effect) {
                                CaptionEffect.None -> Unit
                                is CaptionEffect.PlayAudio ->
                                    bridge.enqueuePlayback(effect.pcm16, effect.sampleRate)
                                CaptionEffect.Finished ->
                                    finishSessionCleanly()
                                is CaptionEffect.Failed ->
                                    failSession(effect.message)
                            }
                        } catch (e: Throwable) {
                            failSession(e.message ?: "Stream error")
                        }
                    }

                    override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                        if (_state.value.busy) {
                            failSession(t.message ?: "WebSocket connection lost")
                        }
                    }

                    override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                        if (_state.value.busy) {
                            finishSessionCleanly()
                        }
                    }
                }

                activeSocket = client.openStream(listener)
            } catch (e: Throwable) {
                failSession(e.message ?: "Could not start interpreting session")
            }
        }
    }

    fun stop() {
        if (_state.value.phase != WorkspacePhase.STREAMING) return
        _state.update { it.copy(phase = WorkspacePhase.FINISHING) }
        scope.launch {
            audioBridge?.stopCapture()
            runCatching { InterpretingForegroundService.stop(appContext) }
            activeSocket?.send(CommunityApiClient.encodeStopFrame())
        }
    }

    fun cancel() {
        cleanupActiveSession()
        _state.update {
            it.copy(
                phase = if (api != null) WorkspacePhase.READY else WorkspacePhase.DISCONNECTED,
                runningSample = false,
            )
        }
    }

    fun destroy() {
        cleanupActiveSession()
        api?.close()
        scope.cancel()
    }

    private fun sendSimulationChunks(webSocket: WebSocket) {
        scope.launch {
            val silence = ByteArray(AndroidAudioBridge.UPLINK_CHUNK_BYTES)
            repeat(12) {
                if (!_state.value.busy) return@launch
                webSocket.send(silence.toByteString(0, silence.size))
                delay(100)
            }
            _state.update {
                if (it.phase == WorkspacePhase.STREAMING) it.copy(phase = WorkspacePhase.FINISHING) else it
            }
            webSocket.send(CommunityApiClient.encodeStopFrame())
        }
    }

    private fun finishSessionCleanly() {
        cleanupActiveSession()
        _state.update {
            it.copy(
                phase = WorkspacePhase.READY,
                runningSample = false,
                finished = true,
            )
        }
    }

    private fun failSession(message: String) {
        cleanupActiveSession()
        _state.update {
            it.copy(
                phase = if (api != null) WorkspacePhase.READY else WorkspacePhase.DISCONNECTED,
                runningSample = false,
                error = message,
            )
        }
    }

    private fun cleanupActiveSession() {
        runCatching { InterpretingForegroundService.stop(appContext) }
        audioBridge?.close()
        audioBridge = null
        activeSocket?.close(1000, "done")
        activeSocket = null
        sessionJob?.cancel()
        sessionJob = null
    }
}
