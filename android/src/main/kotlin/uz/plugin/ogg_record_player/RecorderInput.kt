package uz.plugin.ogg_record_player

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder

/**
 * Owns the Android [AudioRecord] instance and serializes start/stop/release transitions so a
 * concurrent `stop()` unblocks `read()` promptly without colliding with `startRecording()` or
 * `release()`.
 */
internal class RecorderInput {
    companion object {
        const val SAMPLE_RATE = 16_000
        private const val BUFFER_SIZE_FACTOR = 2
        private const val MIN_INTERNAL_BUFFER_BYTES = 4096
        private const val MIN_READ_CHUNK_SHORTS = 320 // 20 ms at 16 kHz
        private const val MAX_READ_CHUNK_SHORTS = 640 // 40 ms at 16 kHz
    }

    sealed interface StartResult {
        data object Started : StartResult
        data object Cancelled : StartResult
        class Failed(val message: String) : StartResult
    }

    private val minBufferBytes: Int = AudioRecord.getMinBufferSize(
        SAMPLE_RATE,
        AudioFormat.CHANNEL_IN_MONO,
        AudioFormat.ENCODING_PCM_16BIT,
    ).coerceAtLeast(1024)

    private val internalBufferBytes: Int = maxOf(minBufferBytes * BUFFER_SIZE_FACTOR, MIN_INTERNAL_BUFFER_BYTES)

    val chunkShorts: Int = minOf(maxOf(minBufferBytes / 4, MIN_READ_CHUNK_SHORTS), MAX_READ_CHUNK_SHORTS)

    private val lock = Any()
    private var record: AudioRecord? = null
    private var started = false
    private var stopThread: Thread? = null

    @SuppressLint("MissingPermission")
    fun start(shouldCancel: () -> Boolean): StartResult {
        val candidate = AudioRecord(
            MediaRecorder.AudioSource.MIC,
            SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
            internalBufferBytes,
        )
        if (candidate.state != AudioRecord.STATE_INITIALIZED) {
            runCatching { candidate.release() }
            return StartResult.Failed("The microphone could not be initialized")
        }
        synchronized(lock) {
            if (shouldCancel()) {
                runCatching { candidate.release() }
                return StartResult.Cancelled
            }
            try {
                candidate.startRecording()
            } catch (e: IllegalStateException) {
                runCatching { candidate.release() }
                return StartResult.Failed(e.localizedMessage ?: "The microphone could not be started")
            }
            if (candidate.recordingState != AudioRecord.RECORDSTATE_RECORDING) {
                runCatching { candidate.release() }
                return StartResult.Failed("The microphone is in use by another app")
            }
            record = candidate
            started = true
        }
        return StartResult.Started
    }

    fun read(buffer: ShortArray): Int {
        val active = synchronized(lock) { if (started) record else null } ?: return -1
        return active.read(buffer, 0, minOf(buffer.size, chunkShorts))
    }

    /** Stops the active [AudioRecord] off the reading thread so a blocked `read()` returns immediately. */
    fun stopAsync() {
        synchronized(lock) {
            if (!started) return
            started = false
            val ar = record ?: return
            val worker = Thread(
                {
                    runCatching {
                        if (ar.recordingState == AudioRecord.RECORDSTATE_RECORDING) {
                            ar.stop()
                        }
                    }
                },
                "ogg_record_player.stop",
            ).apply { isDaemon = true }
            stopThread = worker
            worker.start()
        }
    }

    fun release() {
        val pendingStop: Thread?
        val active: AudioRecord?
        synchronized(lock) {
            pendingStop = stopThread
            stopThread = null
            active = record
            record = null
            started = false
        }
        if (pendingStop != null) {
            runCatching { pendingStop.join(1000) }
        }
        if (active != null) {
            runCatching {
                if (active.recordingState == AudioRecord.RECORDSTATE_RECORDING) {
                    active.stop()
                }
                active.release()
            }
        }
    }
}
