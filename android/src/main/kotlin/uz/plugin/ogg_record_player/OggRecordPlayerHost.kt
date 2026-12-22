package uz.plugin.ogg_record_player

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.mediacodec.MediaCodecUtil
import androidx.media3.exoplayer.source.MediaSource
import uz.plugin.ogg_record_player.OggRecordPlayerApi.CreateCallback
import uz.plugin.ogg_record_player.OggRecordPlayerApi.PlayerListener
import uz.plugin.ogg_record_player.OggRecordPlayerApi.RecorderListener
import java.io.File
import java.util.Collections
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

/**
 * The players and recorders of one attached Flutter engine, behind [OggRecordPlayerApi]. Players are used on the
 * main thread only: Dart already runs there (merged UI/platform thread), and calls from elsewhere are posted.
 * Once [detach]ed, the host emits nothing more, so a detached engine's events never reach a new one.
 */
@OptIn(UnstableApi::class)
internal class OggRecordPlayerHost(private val context: Context) {

    companion object {
        /** What Dart sends when it has no engine id (a background isolate); Flutter numbers engines from 1. */
        const val NO_ENGINE = 0L

        /** The host of every attached engine, by engine id. */
        private val hosts = ConcurrentHashMap<Long, OggRecordPlayerHost>()

        fun attach(engineId: Long, host: OggRecordPlayerHost) {
            hosts.put(engineId, host)?.detach()
        }

        /** Releases [host] and forgets it, unless another host already replaced it for [engineId]. */
        fun detach(engineId: Long, host: OggRecordPlayerHost) {
            hosts.remove(engineId, host)
            host.detach()
        }

        /**
         * The host of the calling engine. Without an engine id the only attached host is used; with several
         * attached, `null`, so a call never lands in another engine.
         */
        fun forEngine(engineId: Long): OggRecordPlayerHost? =
            if (engineId == NO_ENGINE) hosts.values.singleOrNull() else hosts[engineId]

        /** The host that created player or recorder [id]; ids are unique across engines. */
        fun owning(id: Int): OggRecordPlayerHost? = hosts.values.firstOrNull { it.owns(id) }

        private var lastGeneratedId = 0

        @Synchronized
        private fun generateId(): Int {
            lastGeneratedId++
            return lastGeneratedId
        }

        private val mainHandler = Handler(Looper.getMainLooper())

        /** Reads files for [createFromFile] in order, off main; its one thread ends when idle. */
        private val fileIo = ThreadPoolExecutor(0, 1, 30, TimeUnit.SECONDS, LinkedBlockingQueue()) { runnable ->
            Thread(runnable, "ogg_record_player.fileIo").apply { isDaemon = true }
        }

        /**
         * A cold first player spends part of its setup on Media3 listing the device's Opus decoders. The list is
         * cached process-wide, so querying it here off main lets the first real player skip it. Audio focus is
         * untouched.
         */
        fun warmUp(callback: OggRecordPlayerApi.DoneCallback) {
            thread(name = "ogg_record_player.warmUp", isDaemon = true) {
                runCatching { MediaCodecUtil.getDecoderInfos(MimeTypes.AUDIO_OPUS, false, false) }
                mainHandler.post { callback.onDone() }
            }
        }

        private fun onMain(block: () -> Unit) {
            if (Looper.myLooper() == Looper.getMainLooper()) block() else mainHandler.post(block)
        }
    }

    @Volatile
    private var attached = true

    @Volatile
    private var playerListener: PlayerListener? = null

    @Volatile
    private var recorderListener: RecorderListener? = null

    private val players: MutableMap<Int, AudioPlayer> = Collections.synchronizedMap(mutableMapOf())

    /** The microphone permission; the plugin hands it the engine's activity while one is attached. */
    val microphone = MicrophonePermission(context)

    private val recorders = RecorderRegistry(context, ::generateId, object : RecorderListener {
        override fun onCanceled(recorderId: Int, reason: Int) {
            if (attached) recorderListener?.onCanceled(recorderId, reason)
        }

        override fun onStartFailed(recorderId: Int, error: String) {
            if (attached) recorderListener?.onStartFailed(recorderId, error)
        }

        override fun onFinished(recorderId: Int, durationMillis: Long, waveform: ByteArray) {
            if (attached) recorderListener?.onFinished(recorderId, durationMillis, waveform)
        }
    })

    fun owns(id: Int): Boolean = players.containsKey(id) || recorders.contains(id)

    fun setListeners(playerListener: PlayerListener?, recorderListener: RecorderListener?) {
        this.playerListener = playerListener
        this.recorderListener = recorderListener
    }

    // Same checks as Darwin, so both platforms report a missing file the same way instead of an idle player. The
    // checks and the duration scan read the file, so they run off main; the player is registered on main.
    fun createFromFile(path: String?, callback: CreateCallback) {
        if (path.isNullOrEmpty()) {
            callback.fail(PlayerError.INVALID_ARGUMENT, "path must be a non-empty string")
            return
        }
        fileIo.execute {
            val file = File(path)
            val failure: Pair<PlayerError, String?>?
            var duration: Double? = null
            failure = try {
                when {
                    !file.isFile -> PlayerError.FILE_NOT_FOUND to path
                    // Media3 would report a non-Ogg file only after the player exists; Darwin rejects it here too.
                    !file.hasOggSignature() -> PlayerError.INVALID_FILE to "file is not an Ogg stream"
                    else -> {
                        duration = OggOpusDuration.of(file)
                        null
                    }
                }
            } catch (e: Exception) {
                // Anything escaping this worker would crash the app and leave the caller without an answer.
                PlayerError.from(e) to e.localizedMessage
            }
            val knownDuration = duration
            mainHandler.post {
                when {
                    failure != null -> callback.fail(failure.first, failure.second)
                    !attached -> callback.fail(PlayerError.UNKNOWN, "Flutter engine detached before the file was read")
                    else -> registerPlayer(callback, knownDuration) { fileMediaSource(path) }
                }
            }
        }
    }

    fun createFromUrl(url: String?, callback: CreateCallback) {
        if (url == null || !RemoteAudioLoader.isRemote(url)) {
            callback.fail(PlayerError.INVALID_ARGUMENT, "url must be an http or https URL")
            return
        }
        // The loader answers on the main thread.
        RemoteAudioLoader.load(url) { download ->
            if (!attached) {
                callback.fail(PlayerError.UNKNOWN, "Flutter engine detached before the download completed")
                return@load
            }
            download.fold(
                onSuccess = { bytes -> createFromBytes(bytes, callback) },
                onFailure = { error -> callback.fail(PlayerError.from(error), error.localizedMessage) },
            )
        }
    }

    fun createFromBytes(bytes: ByteArray?, callback: CreateCallback) = onMain {
        if (bytes == null || bytes.isEmpty()) {
            callback.fail(PlayerError.INVALID_ARGUMENT, "bytes must not be empty")
            return@onMain
        }
        if (!bytes.hasOggSignature()) {
            callback.fail(PlayerError.INVALID_FILE, "bytes are not an Ogg stream")
            return@onMain
        }
        registerPlayer(callback, OggOpusDuration.of(bytes)) { bytesMediaSource(bytes) }
    }

    private fun registerPlayer(callback: CreateCallback, duration: Double?, mediaSource: () -> MediaSource) {
        val id = try {
            val id = generateId()
            players[id] = AudioPlayer(context, mediaSource(), duration) { emitState(id, it) }
            id
        } catch (e: Exception) {
            callback.fail(PlayerError.from(e), e.localizedMessage)
            return
        }
        callback.onCreated(id)
    }

    fun play(playerId: Int) = onMain {
        val requested = players[playerId]
        // Like iOS, playback waits while a recording owns the microphone and the audio focus.
        if (requested != null && !recorders.isRecording) {
            // Audio focus is shared by the app. Also arbitrate its own players so two voice messages cannot overlap.
            players.values.toList().forEach { player ->
                if (player !== requested) player.pause()
            }
            requested.play()
        }
    }

    fun pause(playerId: Int) = onMain { players[playerId]?.pause() }

    fun stop(playerId: Int) = onMain { players.remove(playerId)?.destroy() }

    /** Waits for the source to be prepared; unknown only when the duration is really unavailable. */
    fun getDuration(playerId: Int, callback: OggRecordPlayerApi.DurationCallback) = onMain {
        val player = players[playerId]
        if (player == null) {
            callback.onDuration(false, 0.0)
        } else {
            player.awaitDuration { seconds -> callback.onDuration(seconds != null, seconds ?: 0.0) }
        }
    }

    fun setPlaybackSpeed(playerId: Int, speed: Double) = onMain {
        players[playerId]?.playbackRate = speed
    }

    fun createRecorder(path: String?): Int = if (path.isNullOrEmpty()) -1 else recorders.create(path)

    fun startRecord(recorderId: Int): String? {
        if (!microphone.isGranted) return "PERMISSION_DENIED"
        onMain { recorders.start(recorderId) { players.values.toList().forEach { it.pause() } } }
        return null
    }

    fun stopRecord(recorderId: Int) = onMain { recorders.stop(recorderId) }

    fun destroyRecorder(recorderId: Int) = onMain { recorders.destroy(recorderId) }

    private fun emitState(id: Int, player: AudioPlayer) {
        if (!attached) return
        playerListener?.onStateChanged(
            id,
            player.state.ordinal,
            player.position,
            player.duration,
            player.playbackRate,
            // Set only when state is Failed, so Dart can tell why playback stopped.
            player.failure?.let { PlayerError.from(it).code },
        )
    }

    /** Called on the main thread when the engine detaches: releases everything and silences later events. */
    fun detach() {
        attached = false
        playerListener = null
        recorderListener = null
        players.values.toList().forEach { it.destroy() }
        players.clear()
        recorders.destroyAll()
    }
}

private fun CreateCallback.fail(playerError: PlayerError, details: String?) {
    onFailed(playerError.code, playerError.message, details)
}
