package com.appcraft.smartdoorbell1

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.media.MediaCodec
import android.media.MediaFormat
import android.util.Log
import java.nio.ByteBuffer
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

/** Plays the camera's AES-wrapped RTP/AAC stream on the phone speaker. */
class LiveAudioPlayer(key: ByteArray) {
    private val cipher = Cipher.getInstance("AES/CBC/NoPadding").apply {
        init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), IvParameterSpec(key))
    }
    private var decoder: MediaCodec? = null
    private var track: AudioTrack? = null
    private var sampleRate = 0
    private var channels = 0
    private var decodedFrames = 0

    @Synchronized
    fun onPacket(packet: ByteArray) {
        if (packet.size <= 12 || (packet[0].toInt() and 0xff) != 0x80 ||
            (packet[1].toInt() and 0x7f) != 97) return
        val encryptedSize = packet.size - 12
        if (encryptedSize == 0 || encryptedSize % 16 != 0) return
        val length = (packet[8].toInt() and 0xff) or
            ((packet[9].toInt() and 0xff) shl 8) or
            ((packet[10].toInt() and 0xff) shl 16) or
            ((packet[11].toInt() and 0xff) shl 24)
        if (length < 7 || length > encryptedSize) return
        try {
            val decoded = cipher.doFinal(packet, 12, encryptedSize)
            if ((decoded[0].toInt() and 0xff) != 0xff ||
                (decoded[1].toInt() and 0xf0) != 0xf0) return
            val frameLength = ((decoded[3].toInt() and 0x03) shl 11) or
                ((decoded[4].toInt() and 0xff) shl 3) or
                ((decoded[5].toInt() and 0xe0) shr 5)
            if (frameLength > length || frameLength < 7) return
            val frequencyIndex = (decoded[2].toInt() shr 2) and 0x0f
            val frequency = sampleRates.getOrNull(frequencyIndex) ?: return
            val channelCount = ((decoded[2].toInt() and 0x01) shl 2) or
                ((decoded[3].toInt() shr 6) and 0x03)
            if (channelCount !in 1..2) return
            if (decoder == null || frequency != sampleRate || channelCount != channels) {
                configure(frequency, channelCount, frequencyIndex)
            }
            val codec = decoder ?: return
            val input = codec.dequeueInputBuffer(0)
            if (input >= 0) {
                codec.getInputBuffer(input)?.apply {
                    clear()
                    put(decoded, 7, frameLength - 7)
                }
                codec.queueInputBuffer(input, 0, frameLength - 7, 0, 0)
            }
            drain(codec)
        } catch (error: Exception) {
            Log.w("SmartDoorBellAudio", "camera audio decode failed", error)
            release()
        }
    }

    private fun configure(frequency: Int, channelCount: Int, frequencyIndex: Int) {
        release()
        sampleRate = frequency
        channels = channelCount
        val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, frequency, channelCount)
        val audioSpecificConfig = byteArrayOf(
            ((2 shl 3) or (frequencyIndex shr 1)).toByte(),
            (((frequencyIndex and 1) shl 7) or (channelCount shl 3)).toByte(),
        )
        format.setByteBuffer("csd-0", ByteBuffer.wrap(audioSpecificConfig))
        decoder = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_AUDIO_AAC).apply {
            configure(format, null, null, 0)
            start()
        }
        Log.i("SmartDoorBellAudio", "AAC playback started: ${frequency}Hz, $channelCount channel(s)")
    }

    private fun drain(codec: MediaCodec) {
        val info = MediaCodec.BufferInfo()
        while (true) {
            val output = codec.dequeueOutputBuffer(info, 0)
            if (output == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                val format = codec.outputFormat
                startTrack(format.getInteger(MediaFormat.KEY_SAMPLE_RATE),
                    format.getInteger(MediaFormat.KEY_CHANNEL_COUNT))
                continue
            }
            if (output < 0) return
            if (info.size > 0) {
                val bytes = ByteArray(info.size)
                codec.getOutputBuffer(output)?.apply {
                    position(info.offset)
                    limit(info.offset + info.size)
                    get(bytes)
                }
                track?.write(bytes, 0, bytes.size)
                decodedFrames += 1
                if (decodedFrames == 1) Log.i("SmartDoorBellAudio", "first camera audio frame played")
            }
            codec.releaseOutputBuffer(output, false)
        }
    }

    private fun startTrack(frequency: Int, channelCount: Int) {
        track?.release()
        val channelMask = if (channelCount == 1) AudioFormat.CHANNEL_OUT_MONO else AudioFormat.CHANNEL_OUT_STEREO
        val minimum = AudioTrack.getMinBufferSize(frequency, channelMask, AudioFormat.ENCODING_PCM_16BIT)
        if (minimum <= 0) return
        track = AudioTrack.Builder()
            .setAudioAttributes(AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
            .setAudioFormat(AudioFormat.Builder()
                .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setSampleRate(frequency)
                .setChannelMask(channelMask).build())
            .setBufferSizeInBytes(minimum * 4)
            .setTransferMode(AudioTrack.MODE_STREAM)
            .build().apply { play() }
    }

    @Synchronized
    fun release() {
        try { decoder?.stop() } catch (_: Exception) {}
        try { decoder?.release() } catch (_: Exception) {}
        decoder = null
        try { track?.stop() } catch (_: Exception) {}
        track?.release()
        track = null
        sampleRate = 0
        channels = 0
        decodedFrames = 0
    }

    companion object {
        private val sampleRates = intArrayOf(96000, 88200, 64000, 48000, 44100, 32000,
            24000, 22050, 16000, 12000, 11025, 8000, 7350)
    }
}
