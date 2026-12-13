package ai.vuilabs.luna.community.audio

import android.annotation.SuppressLint
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.os.SystemClock
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Native Android microphone capture (AudioRecord + LinearResampler + FrameAssembler)
 * and gapless translated speech playback (AudioTrack + BoundedChunkQueue + RecoveringPcmWriter).
 */
class AndroidAudioBridge {
    private data class PlaybackChunk(val pcm16: ByteArray, val sampleRate: Int)

    private val capturing = AtomicBoolean(false)
    private val playing = AtomicBoolean(false)
    private val muted = AtomicBoolean(false)
    private var captureThread: Thread? = null
    private var playbackThread: Thread? = null
    private var audioRecord: AudioRecord? = null
    private var audioTrack: AudioTrack? = null
    private var currentTrackRate: Int = 0
    private val playbackQueue = BoundedChunkQueue<PlaybackChunk>(capacity = 96)
    private val writer = RecoveringPcmWriter()

    fun setMuted(isMuted: Boolean) {
        muted.set(isMuted)
        runCatching {
            audioTrack?.setVolume(if (isMuted) 0f else 1f)
        }
    }

    @SuppressLint("MissingPermission")
    fun startCapture(onFrame: (ByteArray) -> Unit, onError: (Throwable) -> Unit) {
        stopCapture()
        val (record, captureRate) = openAudioRecord()
        audioRecord = record
        capturing.set(true)
        val resampler = LinearResampler(inputRate = captureRate, outputRate = UPLINK_SAMPLE_RATE)
        val assembler = FrameAssembler(frameSizeBytes = UPLINK_CHUNK_BYTES)

        val thread = Thread({
            val shortBuf = ShortArray(captureRate / 20) // 50 ms
            try {
                record.startRecording()
                while (capturing.get()) {
                    val read = record.read(shortBuf, 0, shortBuf.size)
                    if (read > 0) {
                        val resampled = resampler.process(shortBuf, read)
                        if (resampled.isNotEmpty()) {
                            val bytes = Pcm16.shortsToLeBytes(resampled, resampled.size)
                            for (frame in assembler.add(bytes)) {
                                if (!capturing.get()) break
                                onFrame(frame)
                            }
                        }
                    } else if (read < 0) {
                        break
                    }
                }
            } catch (t: Throwable) {
                if (capturing.get()) onError(t)
            } finally {
                runCatching { record.stop() }
                runCatching { record.release() }
            }
        }, "luna-android-capture")
        captureThread = thread
        thread.start()
    }

    fun stopCapture() {
        capturing.set(false)
        runCatching { audioRecord?.stop() }
        captureThread?.join(500)
        captureThread = null
        audioRecord = null
    }

    fun startPlayback() {
        if (playing.getAndSet(true)) return
        playbackQueue.clear()
        val thread = Thread({
            try {
                while (playing.get()) {
                    val chunk = playbackQueue.poll(150) ?: continue
                    if (!playing.get()) break
                    val track = ensureTrack(chunk.sampleRate) ?: continue
                    val data = chunk.pcm16
                    writer.write(
                        size = data.size,
                        active = { playing.get() },
                        now = { SystemClock.elapsedRealtime() },
                        wait = { Thread.sleep(10) },
                        write = { offset, remaining ->
                            track.write(data, offset, remaining, AudioTrack.WRITE_BLOCKING)
                        },
                        rebuild = {
                            releaseTrack()
                            ensureTrack(chunk.sampleRate) != null
                        },
                    )
                }
            } finally {
                releaseTrack()
            }
        }, "luna-android-playback")
        playbackThread = thread
        thread.start()
    }

    fun enqueuePlayback(pcm16: ByteArray, sampleRate: Int) {
        if (!playing.get() || pcm16.isEmpty() || sampleRate <= 0) return
        playbackQueue.offer(PlaybackChunk(pcm16, sampleRate))
    }

    fun stopPlayback() {
        playing.set(false)
        playbackQueue.clear()
        playbackThread?.join(500)
        playbackThread = null
        releaseTrack()
    }

    fun close() {
        stopCapture()
        stopPlayback()
    }

    @SuppressLint("MissingPermission")
    private fun openAudioRecord(): Pair<AudioRecord, Int> {
        val candidates = intArrayOf(UPLINK_SAMPLE_RATE, 48_000, 44_100)
        for (rate in candidates) {
            val minBuf = AudioRecord.getMinBufferSize(
                rate,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
            )
            if (minBuf <= 0) continue
            val record = AudioRecord(
                MediaRecorder.AudioSource.VOICE_RECOGNITION,
                rate,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                maxOf(minBuf * 2, rate / 5 * 2),
            )
            if (record.state == AudioRecord.STATE_INITIALIZED) {
                return record to rate
            }
            record.release()
        }
        throw IllegalStateException("AudioRecord initialization failed on this device")
    }

    private fun ensureTrack(sampleRate: Int): AudioTrack? {
        val existing = audioTrack
        if (existing != null && currentTrackRate == sampleRate && existing.state == AudioTrack.STATE_INITIALIZED) {
            return existing
        }
        releaseTrack()
        val minBuf = AudioTrack.getMinBufferSize(
            sampleRate,
            AudioFormat.CHANNEL_OUT_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        if (minBuf <= 0) return null
        val track = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build()
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(sampleRate)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .build()
            )
            .setBufferSizeInBytes(maxOf(minBuf * 2, sampleRate / 5 * 2))
            .setTransferMode(AudioTrack.MODE_STREAM)
            .build()
        track.setVolume(if (muted.get()) 0f else 1f)
        track.play()
        audioTrack = track
        currentTrackRate = sampleRate
        return track
    }

    private fun releaseTrack() {
        runCatching { audioTrack?.stop() }
        runCatching { audioTrack?.release() }
        audioTrack = null
        currentTrackRate = 0
    }

    companion object {
        const val UPLINK_SAMPLE_RATE = 16_000
        const val UPLINK_CHUNK_BYTES = 3200 // 100 ms @ 16 kHz mono PCM16LE
    }
}
