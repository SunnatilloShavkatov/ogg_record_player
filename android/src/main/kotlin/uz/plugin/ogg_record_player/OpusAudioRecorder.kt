package uz.plugin.ogg_record_player

import android.content.Context
import android.os.Handler
import android.os.Looper
import java.io.File
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.atomic.AtomicBoolean

class OpusAudioRecorder(
    ctx: Context,
    private val recordingAudioFile: File,
    private val callback: Callback? = null
) {
    companion object {
        const val STATE_IDLE = 1
        const val STATE_RECORDING = 2

        private const val MAX_RECORD_DURATION = 60000 * 3

        // Same values as Darwin's `OggOpusRecorder.CancelledReason`, which Dart receives as `reason`.
        const val CANCEL_AUDIO_SESSION_INTERRUPTED = 0
        const val CANCEL_BUFFER_FAILED = 2
        const val CANCEL_UNUSABLE_RECORDING = 4

        private const val MAX_POOLED_BUFFERS = 16

        /**
         * The recorder that last created each file, by path. A cancelled recorder deletes its file from a worker
         * thread, possibly after another recorder already started into the same path. Guarded by itself.
         */
        private val fileOwners = mutableMapOf<String, OpusAudioRecorder>()

        init {
            runCatching { System.loadLibrary("ogg_record_player_plugin") }
        }
    }

    private val input = RecorderInput()
    private val waveformSampler = WaveformSampler()

    // Read buffers travel to the encoding thread; it hands them back here instead of leaving them to the GC.
    private val bufferPool = ConcurrentLinkedQueue<ShortArray>()
    private var totalEncodedSamples = 0L
    @Volatile private var callStop = false
    @Volatile private var cancelEncoding = false
    private val stopping = AtomicBoolean(false)
    @Volatile private var isStopped = false
    @Volatile private var nativeHandle: Long = 0L

    @Volatile
    var instanceState: Int = STATE_IDLE
        private set

    private val queues = RecorderQueues()
    private val mainHandler = Handler(Looper.getMainLooper())

    private val isRunning: Boolean get() = !callStop && !stopping.get() && !isStopped

    // Losing the focus ends the recording; only the loss that actually does reports it, a stop already underway
    // answers itself.
    private val audioFocus = RecorderAudioFocus(ctx, mainHandler) {
        stopRecording(AudioEndStatus.CANCEL, CANCEL_AUDIO_SESSION_INTERRUPTED)
    }

    /** `false` once a stop was requested; a new recording then needs a new instance. */
    val isActive: Boolean get() = !stopping.get()

    private val recordRunnable: Runnable by lazy {
        Runnable recordRunnable@{
            if (!isRunning) return@recordRunnable
            val shortArray = bufferPool.poll() ?: ShortArray(input.chunkShorts)
            val len = input.read(shortArray)
            if (len > 0 && !callStop) {
                waveformSampler.add(shortArray, len)
                queues.fileEncoding.postRunnable(
                    Runnable encodingRunnable@{
                        if (cancelEncoding) return@encodingRunnable
                        val handle = nativeHandle
                        if (handle == 0L) return@encodingRunnable
                        val written = writeFrame(handle, shortArray, len)
                        if (bufferPool.size < MAX_POOLED_BUFFERS) {
                            bufferPool.offer(shortArray)
                        }
                        if (written != 0) {
                            // The encoder rejected audio (e.g. the disk is full): the file would be cut short.
                            stopRecording(AudioEndStatus.CANCEL, CANCEL_UNUSABLE_RECORDING)
                            return@encodingRunnable
                        }
                        totalEncodedSamples += len
                        val durationMs = totalEncodedSamples * 1000L / RecorderInput.SAMPLE_RATE
                        if (durationMs >= MAX_RECORD_DURATION) {
                            stopRecording(AudioEndStatus.SEND)
                        }
                    }
                )
                if (isRunning) {
                    queues.record.postRunnable(recordRunnable)
                }
            } else if (isRunning) {
                // The microphone stopped delivering audio (e.g. taken by another app). Nothing else
                // reports this, so Dart's stop() would wait for an event that never comes.
                stopRecording(AudioEndStatus.CANCEL, CANCEL_BUFFER_FAILED)
            }
        }
    }

    private fun claimFile() = synchronized(fileOwners) {
        fileOwners[recordingAudioFile.absolutePath] = this
        if (recordingAudioFile.exists()) {
            recordingAudioFile.delete()
        }
        recordingAudioFile.createNewFile()
    }

    /**
     * Gives the file up, deleting it when [delete] is set. A file another recorder took over is left alone, and the
     * answer is `false`.
     */
    private fun disownFile(delete: Boolean): Boolean = synchronized(fileOwners) {
        val owned = fileOwners.remove(recordingAudioFile.absolutePath, this)
        if (owned && delete) recordingAudioFile.delete()
        owned
    }

    private fun failStart(message: String) {
        callStop = true
        cancelEncoding = true
        stopping.set(true)
        isStopped = true
        instanceState = STATE_IDLE
        audioFocus.abandon()
        mainHandler.post { callback?.onStartFailed(message) }
        queues.shutdown()
    }

    private fun closeNativeEncoder() {
        val handle = nativeHandle
        nativeHandle = 0L
        if (handle != 0L) stopRecord(handle)
    }

    private fun abortStart(message: String) {
        runCatching {
            closeNativeEncoder()
            input.release()
        }
        disownFile(delete = true)
        failStart(message)
    }

    private val recodeStartRunnable = Runnable {
        if (stopping.get() || isStopped) {
            return@Runnable
        }
        if (!audioFocus.request()) {
            failStart("The audio focus is held by a call or another app")
            return@Runnable
        }
        if (stopping.get() || isStopped) {
            return@Runnable
        }
        try {
            // Inside the try: a missing or unwritable directory throws here, and an exception escaping
            // this runnable would kill the app from the worker thread.
            claimFile()
            val handle = startRecord(recordingAudioFile.absolutePath)
            if (handle == 0L) {
                abortStart("Could not open ${recordingAudioFile.name} for writing")
                return@Runnable
            }
            nativeHandle = handle
            when (val started = input.start { stopping.get() || isStopped }) {
                is RecorderInput.StartResult.Failed -> {
                    abortStart(started.message)
                    return@Runnable
                }
                RecorderInput.StartResult.Cancelled -> return@Runnable
                RecorderInput.StartResult.Started -> Unit
            }
            callStop = false
            cancelEncoding = false
            waveformSampler.reset()
            totalEncodedSamples = 0L
            instanceState = STATE_RECORDING
        } catch (e: Throwable) {
            abortStart(e.localizedMessage ?: "Recording could not be started")
            return@Runnable
        }
        queues.record.postRunnable(recordRunnable)
    }

    fun startRecording() {
        queues.record.postRunnable(recodeStartRunnable)
    }

    /** Returns `false` when a stop was already requested, so the caller must not report a second outcome. */
    fun stopRecording(endStatus: AudioEndStatus): Boolean = stopRecording(endStatus, cancelReason = null)

    private fun stopRecording(endStatus: AudioEndStatus, cancelReason: Int?): Boolean {
        if (!stopping.compareAndSet(false, true)) return false
        callStop = true
        if (endStatus == AudioEndStatus.CANCEL) {
            cancelEncoding = true
        }
        queues.record.cancelRunnable(recodeStartRunnable)
        // Unblock any AudioRecord.read() waiting on hardware without waiting behind it on recordQueue.
        input.stopAsync()
        queues.record.postRunnable(Runnable {
            stopRecordingInternal(endStatus, cancelReason)
        })
        return true
    }

    private fun stopRecordingInternal(endStatus: AudioEndStatus, cancelReason: Int?) {
        if (isStopped) return
        isStopped = true
        callStop = true

        input.release()
        audioFocus.abandon()
        instanceState = STATE_IDLE

        // recordSamples is written on recordQueue (where this runs), so read a snapshot on the other thread.
        val waveformSamples = waveformSampler.snapshot()

        // stopRecord() must run on fileEncodingQueue after all pending writeFrame
        // runnables, otherwise the native encoder is leaked and the file stays open.
        queues.fileEncoding.postRunnable(Runnable {
            val handle = nativeHandle
            nativeHandle = 0L
            // False for a recording too short to form a valid stream, or one with write errors.
            val finalized = handle != 0L && stopRecord(handle)
            val owned = disownFile(delete = endStatus == AudioEndStatus.CANCEL || !finalized)
            if (endStatus == AudioEndStatus.CANCEL) {
                if (cancelReason != null) {
                    mainHandler.post { callback?.onCancel(cancelReason) }
                }
            } else if (!finalized || !owned) {
                mainHandler.post { callback?.onCancel(CANCEL_UNUSABLE_RECORDING) }
            } else {
                val duration = totalEncodedSamples * 1000L / RecorderInput.SAMPLE_RATE
                val waveForm = getWaveform2(waveformSamples, waveformSamples.size) ?: ByteArray(0)
                mainHandler.post {
                    callback?.sendAudio(
                        recordingAudioFile,
                        duration,
                        waveForm
                    )
                }
            }
            // Shut down worker threads to avoid thread leaks
            queues.shutdown()
        })
    }

    private external fun startRecord(path: String): Long
    private external fun writeFrame(handle: Long, frame: ShortArray, len: Int): Int
    private external fun stopRecord(handle: Long): Boolean
    private external fun getWaveform2(arr: ShortArray, len: Int): ByteArray?

    interface Callback {
        fun onCancel(reason: Int)
        fun onStartFailed(message: String)
        fun sendAudio(file: File, duration: Long, waveForm: ByteArray)
    }
}
