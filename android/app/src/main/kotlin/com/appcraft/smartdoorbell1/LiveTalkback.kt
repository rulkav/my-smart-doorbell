package com.appcraft.smartdoorbell1

import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaCodec
import android.media.MediaFormat
import android.media.MediaRecorder
import android.util.Log
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread

/** Captures the phone microphone and sends AAC frames to the active relay. */
class LiveTalkback(private val sendFrame: (ByteArray) -> Unit) {
    private val running = AtomicBoolean(false)
    private var recorder: AudioRecord? = null
    private var encoder: MediaCodec? = null
    private var worker: Thread? = null

    fun start() {
        if (running.get()) return
        val sampleRate = 16000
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
        val codec = try {
            MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC).apply {
                val format = MediaFormat.createAudioFormat(
                    MediaFormat.MIMETYPE_AUDIO_AAC, sampleRate, 1,
                ).apply {
                    setInteger(MediaFormat.KEY_AAC_PROFILE, 2)
                    setInteger(MediaFormat.KEY_BIT_RATE, 32000)
                    setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 2048)
                }
                configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
                start()
            }
        } catch (error: Throwable) {
            audio.release()
            throw error
        }
        try {
            audio.startRecording()
            check(audio.recordingState == AudioRecord.RECORDSTATE_RECORDING) {
                "Microphone could not start."
            }
        } catch (error: Throwable) {
            audio.release()
            codec.stop()
            codec.release()
            throw error
        }
        recorder = audio
        encoder = codec
        running.set(true)
        worker = thread(name = "SmartDoorBellTalkback", isDaemon = true) {
            encodeLoop(audio, codec)
        }
    }

    private fun encodeLoop(audio: AudioRecord, codec: MediaCodec) {
        val pcm = ByteArray(2048) // One 1024-sample AAC-LC frame at 16 kHz.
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
                    timeUs += 64000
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
                        sendFrame(bytes)
                        frameCount += 1
                        if (frameCount == 1) Log.i("SmartDoorBellAudio", "first microphone AAC frame sent")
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
            try { codec.stop() } catch (_: Throwable) {}
            codec.release()
        }
    }

    fun stop() {
        running.set(false)
        try { recorder?.stop() } catch (_: Throwable) {}
        worker?.join(500)
        recorder = null
        encoder = null
        worker = null
    }
}
