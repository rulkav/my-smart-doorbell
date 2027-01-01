package com.appcraft.smartdoorbell1

import android.media.MediaCodec
import android.media.MediaFormat
import android.media.MediaMuxer
import android.media.MediaMetadataRetriever
import android.graphics.Bitmap
import android.util.Log
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

/** Muxes the camera's already encoded H.264/H.265 NAL units into a local MP4. */
class LiveMp4Recorder(private val output: File, private val recordAudio: Boolean = true) {
    private val partial = File(output.parentFile, output.name + ".partial")
    private var muxer: MediaMuxer? = null
    private var track = -1
    private var audioTrack = -1
    private var audioFormat: MediaFormat? = null
    private var audioRate = 0
    private var audioSamples = 0L
    private val pendingAudio = ArrayList<ByteArray>()
    private var mime: String? = null
    private var sps: ByteArray? = null
    private var pps: ByteArray? = null
    private var vps: ByteArray? = null
    private var firstFrameNs = 0L
    private var lastTimeUs = -1L
    private var samples = 0
    private var finished = false

    val path: String get() = output.absolutePath

    @Synchronized
    fun onAudioPacket(packet: ByteArray, key: ByteArray) {
        if (!recordAudio || finished || packet.size <= 12 || key.size != 16 ||
            (packet[0].toInt() and 0xff) != 0x80 || (packet[1].toInt() and 0x7f) != 97) return
        val encryptedSize = packet.size - 12
        if (encryptedSize % 16 != 0) return
        val length = (packet[8].toInt() and 0xff) or
            ((packet[9].toInt() and 0xff) shl 8) or
            ((packet[10].toInt() and 0xff) shl 16) or
            ((packet[11].toInt() and 0xff) shl 24)
        if (length < 7 || length > encryptedSize) return
        try {
            val cipher = Cipher.getInstance("AES/CBC/NoPadding").apply {
                init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), IvParameterSpec(key))
            }
            val frame = cipher.doFinal(packet, 12, encryptedSize)
            if ((frame[0].toInt() and 0xff) != 0xff || (frame[1].toInt() and 0xf0) != 0xf0) return
            val frameLength = ((frame[3].toInt() and 3) shl 11) or
                ((frame[4].toInt() and 0xff) shl 3) or ((frame[5].toInt() and 0xe0) shr 5)
            if (frameLength !in 8..length) return
            val rateIndex = (frame[2].toInt() shr 2) and 0x0f
            val rates = intArrayOf(96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050,
                16000, 12000, 11025, 8000, 7350)
            val rate = rates.getOrNull(rateIndex) ?: return
            val channels = ((frame[2].toInt() and 1) shl 2) or ((frame[3].toInt() shr 6) and 3)
            if (channels !in 1..2) return
            if (audioFormat == null) {
                audioRate = rate
                val asc = byteArrayOf(((2 shl 3) or (rateIndex shr 1)).toByte(),
                    (((rateIndex and 1) shl 7) or (channels shl 3)).toByte())
                audioFormat = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, rate, channels).apply {
                    setByteBuffer("csd-0", ByteBuffer.wrap(asc))
                }
            }
            if (rate != audioRate) return
            val payload = frame.copyOfRange(7, frameLength)
            if (muxer != null && audioTrack >= 0) writeAudio(payload)
            else if (muxer == null && pendingAudio.size < 200) pendingAudio.add(payload)
        } catch (error: Exception) {
            Log.w("SmartDoorBellVideo", "Could not record camera audio", error)
        }
    }

    private fun writeAudio(payload: ByteArray) {
        val timeUs = audioSamples * 1024L * 1000000L / audioRate
        val info = MediaCodec.BufferInfo().apply { set(0, payload.size, timeUs, 0) }
        muxer?.writeSampleData(audioTrack, ByteBuffer.wrap(payload), info)
        audioSamples++
    }

    @Synchronized
    fun onNal(data: ByteArray, streamMime: String) {
        if (finished) return
        if (mime == null) mime = streamMime
        if (mime != streamMime) return
        try {
            for (unit in splitNalUnits(data)) {
                val type = if (streamMime == "video/hevc") {
                    (unit[4].toInt() and 0x7e) shr 1
                } else {
                    unit[4].toInt() and 0x1f
                }
                if (streamMime == "video/hevc") {
                    when (type) {
                        32 -> vps = unit
                        33 -> sps = unit
                        34 -> pps = unit
                    }
                } else {
                    when (type) {
                        7 -> sps = unit
                        8 -> pps = unit
                    }
                }
                val keyFrame = if (streamMime == "video/hevc") type in 16..21 else type == 5
                val picture = if (streamMime == "video/hevc") type in 0..31 else type in 1..5
                if (!picture) continue
                if (muxer == null) {
                    if (!keyFrame || sps == null || pps == null ||
                        (streamMime == "video/hevc" && vps == null)) continue
                    startMuxer(streamMime)
                }
                val nowNs = System.nanoTime()
                if (firstFrameNs == 0L) firstFrameNs = nowNs
                // MP4 time scales may round microseconds to milliseconds.
                val timeUs = maxOf(lastTimeUs + 1000, (nowNs - firstFrameNs) / 1000)
                val info = MediaCodec.BufferInfo().apply {
                    set(0, unit.size, timeUs, if (keyFrame) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)
                }
                muxer!!.writeSampleData(track, ByteBuffer.wrap(unit), info)
                lastTimeUs = timeUs
                samples++
            }
        } catch (error: Exception) {
            Log.e("SmartDoorBellVideo", "MP4 recording failed", error)
            discard()
        }
    }

    private fun startMuxer(streamMime: String) {
        output.parentFile?.mkdirs()
        partial.delete()
        val format = MediaFormat.createVideoFormat(streamMime, 1920, 1080)
        if (streamMime == "video/hevc") {
            format.setByteBuffer("csd-0", ByteBuffer.wrap(vps!! + sps!! + pps!!))
        } else {
            format.setByteBuffer("csd-0", ByteBuffer.wrap(sps!!))
            format.setByteBuffer("csd-1", ByteBuffer.wrap(pps!!))
        }
        val created = MediaMuxer(partial.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        try {
            track = created.addTrack(format)
            audioFormat?.let { audioTrack = created.addTrack(it) }
            created.start()
            muxer = created
            if (audioTrack >= 0) {
                pendingAudio.forEach { writeAudio(it) }
                pendingAudio.clear()
            }
        } catch (error: Exception) {
            created.release()
            throw error
        }
    }

    @Synchronized
    fun finish(): String? {
        if (finished) return null
        finished = true
        val active = muxer
        muxer = null
        try {
            if (active != null) {
                try {
                    active.stop()
                } finally {
                    active.release()
                }
            }
            if (samples == 0 || partial.length() == 0L || !partial.renameTo(output)) {
                partial.delete()
                return null
            }
            try {
                val retriever = MediaMetadataRetriever()
                retriever.setDataSource(output.absolutePath)
                val frame = retriever.getFrameAtTime(1000000)
                if (frame != null) {
                    val thumbnail = File(output.parentFile, output.name.removeSuffix(".mp4") + ".jpg")
                    FileOutputStream(thumbnail).use { frame.compress(Bitmap.CompressFormat.JPEG, 75, it) }
                    frame.recycle()
                }
                retriever.release()
            } catch (error: Exception) {
                Log.w("SmartDoorBellVideo", "Could not create thumbnail", error)
            }
            return output.absolutePath
        } catch (error: Exception) {
            Log.e("SmartDoorBellVideo", "Could not finalize MP4", error)
            partial.delete()
            return null
        }
    }

    private fun discard() {
        finished = true
        val active = muxer
        muxer = null
        try { active?.stop() } catch (_: Exception) {}
        try { active?.release() } catch (_: Exception) {}
        partial.delete()
    }

    private fun splitNalUnits(data: ByteArray): List<ByteArray> {
        val starts = ArrayList<Int>()
        var index = 0
        while (index <= data.size - 5) {
            if (data[index] == 0.toByte() && data[index + 1] == 0.toByte() &&
                data[index + 2] == 0.toByte() && data[index + 3] == 1.toByte()) {
                starts.add(index)
                index += 4
            } else {
                index++
            }
        }
        return starts.mapIndexedNotNull { position, start ->
            val end = starts.getOrNull(position + 1) ?: data.size
            if (end > start + 4) data.copyOfRange(start, end) else null
        }
    }
}
