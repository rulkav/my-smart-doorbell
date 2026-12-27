package com.appcraft.smartdoorbell1

import android.media.MediaCodec
import android.media.MediaFormat
import android.media.MediaMuxer
import android.util.Log
import java.io.File
import java.nio.ByteBuffer

/** Muxes the camera's already encoded H.264/H.265 NAL units into a local MP4. */
class LiveMp4Recorder(private val output: File) {
    private val partial = File(output.parentFile, output.name + ".partial")
    private var muxer: MediaMuxer? = null
    private var track = -1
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
            created.start()
            muxer = created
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
