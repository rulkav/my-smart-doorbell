package com.appcraft.smartdoorbell1

import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaCodec
import android.media.MediaFormat
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.NoiseSuppressor
import android.media.audiofx.AutomaticGainControl
import android.util.Log
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread

data class TalkbackFormat(
    val mime: String,
    val sampleRate: Int,
    val frameBytes: Int,
    val payloadType: Int,
) {
    companion object {
        fun forCamera(oem: String?): TalkbackFormat {
            val model = oem.orEmpty().lowercase(java.util.Locale.US)
            if (model in setOf("via-db-t8w", "via-db-z8a", "via-db-z5", "via-paso_r2", "via-db-z6")) {
                return TalkbackFormat(MediaFormat.MIMETYPE_AUDIO_AAC, 16000, 2048, 97)
            }
            if (model.startsWith("eken-db-h9r")) {
                return TalkbackFormat(MediaFormat.MIMETYPE_AUDIO_AAC, 48000, 2048, 97)
            }
            if (model.startsWith("eken-db-z9")) {
                throw IllegalStateException("This camera needs a proprietary talkback codec.")
            }
            if (model.startsWith("via") || model in setOf(
                "eken-z20", "eken-z26", "eken-z20s", "eken-mini01", "eken-z20l",
                "eken-z30", "eken-mini02", "eken-z21", "eken-z22", "eken-mini01s",
            )) {
                return TalkbackFormat(MediaFormat.MIMETYPE_AUDIO_AMR_NB, 8000, 320, 88)
            }
            return TalkbackFormat(MediaFormat.MIMETYPE_AUDIO_AMR_WB, 16000, 640, 98)
        }
    }
}

/** Captures the phone microphone and sends camera-compatible audio frames to the relay. */
class LiveTalkback(
    private val format: TalkbackFormat,
    private val sendFrame: (ByteArray, Int) -> Unit,
) {
    private val running = AtomicBoolean(false)
    private var recorder: AudioRecord? = null
    private var encoder: MediaCodec? = null
    private var worker: Thread? = null
    val isRunning: Boolean get() = running.get()
    val isStopped: Boolean get() = worker?.isAlive != true

    fun start() {
        if (running.get()) return
        val sampleRate = format.sampleRate
        val minimum = AudioRecord.getMinBufferSize(
            sampleRate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT,
        )
        require(minimum > 0) { "Microphone format is unavailable." }
        val audio = AudioRecord(
            MediaRecorder.AudioSource.VOICE_COMMUNICATION,
            sampleRate,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
            maxOf(minimum * 2, 4096),
        )
        if (audio.state != AudioRecord.STATE_INITIALIZED) {
            audio.release()
            error("Microphone could not be initialized.")
        }
        val effects = listOfNotNull(
            try { if (AcousticEchoCanceler.isAvailable()) AcousticEchoCanceler.create(audio.audioSessionId) else null } catch (_: Throwable) { null },
            try { if (NoiseSuppressor.isAvailable()) NoiseSuppressor.create(audio.audioSessionId) else null } catch (_: Throwable) { null },
            try { if (AutomaticGainControl.isAvailable()) AutomaticGainControl.create(audio.audioSessionId) else null } catch (_: Throwable) { null },
        )
        effects.forEach { try { it.enabled = true } catch (_: Throwable) {} }
        val codec = try {
            MediaCodec.createEncoderByType(format.mime).apply {
                val format = MediaFormat.createAudioFormat(
                    this@LiveTalkback.format.mime, sampleRate, 1,
                ).apply {
                    if (this@LiveTalkback.format.mime == MediaFormat.MIMETYPE_AUDIO_AAC) {
                        setInteger(MediaFormat.KEY_AAC_PROFILE, 2)
                        setInteger(MediaFormat.KEY_BIT_RATE, 32000)
                    } else {
                        setInteger(MediaFormat.KEY_BIT_RATE, 12200)
                    }
                    setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, this@LiveTalkback.format.frameBytes)
                }
                configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
                start()
            }
        } catch (error: Throwable) {
            effects.forEach { it.release() }
            audio.release()
            throw error
        }
        try {
            audio.startRecording()
            check(audio.recordingState == AudioRecord.RECORDSTATE_RECORDING) {
                "Microphone could not start."
            }
        } catch (error: Throwable) {
            effects.forEach { it.release() }
            audio.release()
            codec.stop()
            codec.release()
            throw error
        }
        recorder = audio
        encoder = codec
        running.set(true)
        worker = thread(name = "SmartDoorBellTalkback", isDaemon = true) {
            encodeLoop(audio, codec, effects)
        }
    }

    private fun encodeLoop(audio: AudioRecord, codec: MediaCodec, effects: List<android.media.audiofx.AudioEffect>) {
        val pcm = ByteArray(format.frameBytes)
        var timeUs = 0L
        var frameCount = 0
        try {
            while (running.get()) {
                var filled = 0
                while (running.get() && filled < pcm.size) {
                    val count = audio.read(pcm, filled, pcm.size - filled)
                    if (count <= 0) error("Microphone read failed: $count")
                    filled += count
                }
                if (!running.get()) break
                val input = codec.dequeueInputBuffer(100000)
                if (input >= 0) {
                    codec.getInputBuffer(input)?.apply { clear(); put(pcm) }
                    codec.queueInputBuffer(input, 0, pcm.size, timeUs, 0)
                    timeUs += (pcm.size / 2) * 1000000L / format.sampleRate
                }
                val info = MediaCodec.BufferInfo()
                while (running.get()) {
                    val output = codec.dequeueOutputBuffer(info, 0)
                    if (output < 0) break
                    if (info.size > 0 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) {
                        val bytes = ByteArray(info.size)
                        codec.getOutputBuffer(output)?.apply {
                            position(info.offset)
                            limit(info.offset + info.size)
                            get(bytes)
                        }
                        sendFrame(bytes, format.payloadType)
                        frameCount += 1
                        if (frameCount == 1) Log.i("SmartDoorBellAudio", "first microphone ${format.mime} frame sent")
                    }
                    codec.releaseOutputBuffer(output, false)
                }
            }
        } catch (error: Throwable) {
            if (running.get()) Log.e("SmartDoorBellAudio", "talkback failed", error)
        } finally {
            running.set(false)
            try { audio.stop() } catch (_: Throwable) {}
            audio.release()
            effects.forEach { try { it.release() } catch (_: Throwable) {} }
            try { codec.stop() } catch (_: Throwable) {}
            codec.release()
        }
    }

    fun stop() {
        running.set(false)
        try { recorder?.stop() } catch (_: Throwable) {}
        worker?.join(2000)
        if (isStopped) {
            recorder = null
            encoder = null
            worker = null
        }
    }
}
