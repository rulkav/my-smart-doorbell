package com.appcraft.smartdoorbell1

import android.graphics.Bitmap
import android.graphics.SurfaceTexture
import android.content.Context
import android.media.MediaCodec
import android.media.MediaFormat
import android.media.AudioManager
import android.os.Environment
import android.util.Log
import android.view.Surface
import android.view.TextureView
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.atomic.AtomicLong
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

object LiveVideoRegistry {
    var current: LiveVideoSurface? = null
    var pendingKey: String? = null
    var pendingRelay: RelayConfig? = null
    var audioBlocked = false
    var talkRequested = false
    var recording: LiveMp4Recorder? = null

    fun startRecording(path: String, recordAudio: Boolean) {
        if (recording?.path == path) return
        recording?.finish()
        recording = LiveMp4Recorder(File(path), recordAudio)
    }

    fun stopRecording(): String? {
        val active = recording ?: return null
        recording = null
        return active.finish()
    }
}

data class RelayConfig(
    val clientId: String,
    val cameraId: String,
    val host: String,
    val videoPort: Int,
    val audioPort: Int,
    val speakPort: Int,
    val useKcp: Boolean,
    val cameraOem: String?,
)

class LiveVideoViewFactory : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView = LiveVideoSurface(context)
}

class LiveVideoSurface(private val context: Context) : PlatformView, TextureView.SurfaceTextureListener {
    private val view = TextureView(context)
    private var codec: MediaCodec? = null
    private var surface: Surface? = null
    private var cipher: Cipher? = null
    private var audioPlayer: LiveAudioPlayer? = null
    private var talkback: LiveTalkback? = null
    private val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private var previousAudioMode: Int? = null
    private var mime: String? = null
    private var relay: LiveRelayReceiver? = null
    private var activeRelayConfig: RelayConfig? = null
    private var activeKey: String? = null
    private val fragmentedNal = ByteArrayOutputStream()
    private var fragmentActive = false
    private var sps: ByteArray? = null
    private var pps: ByteArray? = null
    private var vps: ByteArray? = null
    private val receivedBytes = AtomicLong(0)
    private val videoPackets = AtomicLong(0)
    private val lastVideoAt = AtomicLong(0)
    private var lastStatsAt = System.currentTimeMillis()
    private var lastReceivedStatsBytes = 0L
    private var lastSentStatsBytes = 0L
    private var downKbps = 0
    private var upKbps = 0
    private var timestampUs = 0L

    init {
        view.surfaceTextureListener = this
        LiveVideoRegistry.current = this
        LiveVideoRegistry.pendingKey?.let { configure(it) }
        LiveVideoRegistry.pendingRelay?.let { startRelay(it) }
    }

    override fun getView() = view
    override fun dispose() {
        stop(clearConfig = false)
        surface?.release()
        surface = null
        if (LiveVideoRegistry.current === this) LiveVideoRegistry.current = null
    }
    override fun onSurfaceTextureAvailable(texture: SurfaceTexture, width: Int, height: Int) {
        surface = Surface(texture)
        Log.i("SmartDoorBellVideo", "texture available ${width}x$height")
        LiveVideoRegistry.pendingKey?.let { configure(it) }
        LiveVideoRegistry.pendingRelay?.let { startRelay(it) }
    }
    override fun onSurfaceTextureSizeChanged(texture: SurfaceTexture, width: Int, height: Int) = Unit
    override fun onSurfaceTextureUpdated(texture: SurfaceTexture) = Unit
    override fun onSurfaceTextureDestroyed(texture: SurfaceTexture): Boolean {
        stop(clearConfig = false)
        surface?.release()
        surface = null
        return true
    }

    fun configure(key: String) {
        LiveVideoRegistry.pendingKey = key
        if (key.toByteArray(Charsets.UTF_8).size != 16) {
            Log.w("SmartDoorBellVideo", "invalid key length=${key.toByteArray(Charsets.UTF_8).size}")
            return
        }
        if (activeKey == key && cipher != null && audioPlayer != null) return
        val bytes = key.toByteArray(Charsets.UTF_8)
        audioPlayer?.release()
        audioPlayer = LiveAudioPlayer(bytes)
        cipher = Cipher.getInstance("AES/CBC/NoPadding").apply {
            init(Cipher.DECRYPT_MODE, SecretKeySpec(bytes, "AES"), IvParameterSpec(bytes))
        }
        activeKey = key
        Log.i("SmartDoorBellVideo", "configured decoder key")
    }

    fun startRelay(config: RelayConfig) {
        LiveVideoRegistry.pendingRelay = config
        if (surface == null || cipher == null) {
            Log.i("SmartDoorBellVideo", "relay pending surface=${surface != null} cipher=${cipher != null}")
            return
        }
        if (relay != null && activeRelayConfig == config) return
        stopTalk()
        relay?.stop()
        relay = LiveRelayReceiver(
            config.clientId,
            config.cameraId,
            config.host,
            config.videoPort,
            config.audioPort,
            config.speakPort,
            config.useKcp,
            onAudioPacket = { packet ->
                activeKey?.let { LiveVideoRegistry.recording?.onAudioPacket(packet, it.toByteArray(Charsets.UTF_8)) }
                if (!LiveVideoRegistry.audioBlocked) audioPlayer?.onPacket(packet)
            },
            onPacket = { packet -> push(packet) },
        ).also {
            it.start()
            it.setAudioBlocked(LiveVideoRegistry.audioBlocked)
        }
        activeRelayConfig = config
        if (LiveVideoRegistry.talkRequested) {
            try { startTalk() } catch (error: Throwable) {
                Log.e("SmartDoorBellAudio", "could not restore talkback", error)
            }
        }
    }

    fun push(packet: ByteArray) {
        if (packet.size <= 12 || cipher == null || surface == null) {
            return
        }
        receivedBytes.addAndGet(packet.size.toLong())
        val streamType = packet[1].toInt() and 0x7f
        if (streamType != 96 && streamType != 100) return
        videoPackets.incrementAndGet()
        lastVideoAt.set(System.currentTimeMillis())
        val encrypted = packet.copyOfRange(12, packet.size)
        if (encrypted.isEmpty() || encrypted.size % 16 != 0) return
        val plainLength = readLittleEndianInt(packet, 8)
        val decrypted = try {
            cipher!!.doFinal(encrypted)
        } catch (error: Exception) {
            Log.w("SmartDoorBellVideo", "decrypt failed packet=${packet.size}", error)
            return
        }
        val payload =
            if (plainLength in 0..decrypted.size) decrypted.copyOf(plainLength) else decrypted
        val isH265 = streamType == 100
        if (mime == null) mime = if (isH265) "video/hevc" else "video/avc"
        if ((isH265 && mime != "video/hevc") || (!isH265 && mime != "video/avc")) return
        val nal = (if (isH265) assembleH265Nal(payload) else assembleNal(payload)) ?: return
        LiveVideoRegistry.recording?.onNal(nal, mime!!)
        queueNal(nal)
    }

    private fun assembleNal(payload: ByteArray): ByteArray? {
        if (payload.isEmpty()) return null
        return when (payload[0].toInt() and 0x1f) {
            28 -> { // H.264 FU-A
                if (payload.size < 3) return null
                val flags = payload[1].toInt() and 0xff
                if (flags and 0x80 != 0) {
                    fragmentedNal.reset()
                    fragmentedNal.write(byteArrayOf(0, 0, 0, 1))
                    fragmentedNal.write((payload[0].toInt() and 0xe0) or (flags and 0x1f))
                    fragmentActive = true
                }
                if (!fragmentActive) return null
                fragmentedNal.write(payload, 2, payload.size - 2)
                if (fragmentedNal.size() > 4 * 1024 * 1024) {
                    fragmentedNal.reset()
                    fragmentActive = false
                    return null
                }
                if (flags and 0x40 != 0) {
                    fragmentActive = false
                    fragmentedNal.toByteArray()
                } else null
            }
            24 -> { // STAP-A
                val out = ByteArrayOutputStream(); var index = 1
                while (index + 2 <= payload.size) {
                    val size = ((payload[index].toInt() and 0xff) shl 8) or (payload[index + 1].toInt() and 0xff)
                    index += 2; if (size == 0 || index + size > payload.size) break
                    out.write(byteArrayOf(0, 0, 0, 1)); out.write(payload, index, size); index += size
                }; out.toByteArray()
            }
            else -> byteArrayOf(0, 0, 0, 1) + payload
        }
    }

    private fun nalUnits(data: ByteArray): List<ByteArray> {
        val starts = ArrayList<Int>()
        var index = 0
        while (index <= data.size - 5) {
            if (data[index] == 0.toByte() && data[index + 1] == 0.toByte() &&
                data[index + 2] == 0.toByte() && data[index + 3] == 1.toByte()) {
                starts.add(index)
                index += 4
            } else index++
        }
        return starts.mapIndexedNotNull { position, start ->
            val end = starts.getOrNull(position + 1) ?: data.size
            if (end > start + 4) data.copyOfRange(start, end) else null
        }
    }

    private fun queueNal(nal: ByteArray) {
        try {
            val codecMime = mime ?: return
            for (unit in nalUnits(nal)) {
                val type = if (codecMime == "video/hevc")
                    (unit[4].toInt() and 0x7e) shr 1 else unit[4].toInt() and 0x1f
                if (codecMime == "video/hevc") {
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
                val keyFrame = if (codecMime == "video/hevc") type in 16..21 else type == 5
                val picture = if (codecMime == "video/hevc") type in 0..31 else type in 1..5
                if (!picture) continue
                if (codec == null) {
                    if (!keyFrame || sps == null || pps == null ||
                        (codecMime == "video/hevc" && vps == null)) continue
                    Log.i("SmartDoorBellVideo", "starting decoder at key frame mime=$codecMime")
                    val format = MediaFormat.createVideoFormat(codecMime, 1920, 1080)
                    if (codecMime == "video/hevc") {
                        format.setByteBuffer("csd-0", java.nio.ByteBuffer.wrap(vps!! + sps!! + pps!!))
                    } else {
                        format.setByteBuffer("csd-0", java.nio.ByteBuffer.wrap(sps!!))
                        format.setByteBuffer("csd-1", java.nio.ByteBuffer.wrap(pps!!))
                    }
                    codec = MediaCodec.createDecoderByType(codecMime).apply {
                        configure(format, surface, null, 0)
                        start()
                    }
                }
                val decoder = codec ?: continue
                val input = decoder.dequeueInputBuffer(10000)
                if (input >= 0) {
                    val buffer = decoder.getInputBuffer(input)
                    if (buffer != null && buffer.capacity() >= unit.size) {
                        buffer.clear()
                        buffer.put(unit)
                        decoder.queueInputBuffer(input, 0, unit.size, timestampUs, 0)
                        timestampUs += 33333
                    } else {
                        decoder.queueInputBuffer(input, 0, 0, timestampUs, 0)
                    }
                }
                val info = MediaCodec.BufferInfo()
                var output = decoder.dequeueOutputBuffer(info, 0)
                while (output >= 0) {
                    decoder.releaseOutputBuffer(output, true)
                    output = decoder.dequeueOutputBuffer(info, 0)
                }
            }
        } catch (error: Exception) {
            Log.e("SmartDoorBellVideo", "codec failed", error)
            resetDecoder()
        }
    }

    private fun assembleH265Nal(payload: ByteArray): ByteArray? {
        if (payload.size < 2) return null
        return if (((payload[0].toInt() and 0x7e) shr 1) == 49) { // HEVC FU
            if (payload.size < 4) return null
            val flags = payload[2].toInt() and 0xff
            if (flags and 0x80 != 0) {
                fragmentedNal.reset()
                fragmentedNal.write(byteArrayOf(0, 0, 0, 1))
                fragmentedNal.write((payload[0].toInt() and 0x81) or ((flags and 0x3f) shl 1))
                fragmentedNal.write(payload[1].toInt())
                fragmentActive = true
            }
            if (!fragmentActive) return null
            fragmentedNal.write(payload, 3, payload.size - 3)
            if (fragmentedNal.size() > 4 * 1024 * 1024) {
                fragmentedNal.reset()
                fragmentActive = false
                return null
            }
            if (flags and 0x40 != 0) {
                fragmentActive = false
                fragmentedNal.toByteArray()
            } else null
        } else byteArrayOf(0, 0, 0, 1) + payload
    }

    private fun readLittleEndianInt(data: ByteArray, offset: Int): Int {
        if (data.size < offset + 4) return -1
        return (data[offset].toInt() and 0xff) or
            ((data[offset + 1].toInt() and 0xff) shl 8) or
            ((data[offset + 2].toInt() and 0xff) shl 16) or
            ((data[offset + 3].toInt() and 0xff) shl 24)
    }

    fun stop(clearConfig: Boolean = true) {
        stopTalk()
        relay?.stop()
        relay = null
        activeRelayConfig = null
        audioPlayer?.release()
        audioPlayer = null
        cipher = null
        activeKey = null
        mime = null
        sps = null
        pps = null
        vps = null
        timestampUs = 0L
        if (clearConfig) {
            LiveVideoRegistry.pendingRelay = null
            LiveVideoRegistry.pendingKey = null
            LiveVideoRegistry.talkRequested = false
            LiveVideoRegistry.audioBlocked = false
        }
        resetDecoder()
    }

    private fun resetDecoder() {
        try {
            codec?.stop()
            codec?.release()
        } catch (_: Exception) {
        } finally {
            codec = null
            fragmentedNal.reset()
            fragmentActive = false
        }
    }

    fun stats(): Map<String, Any> {
        val now = System.currentTimeMillis()
        val received = receivedBytes.get()
        val sent = relay?.sentBytes?.get() ?: 0L
        val elapsed = now - lastStatsAt
        if (elapsed >= 500) {
            downKbps = (((received - lastReceivedStatsBytes) * 1000.0) / elapsed / 1024.0).toInt()
            upKbps = (((sent - lastSentStatsBytes) * 1000.0) / elapsed / 1024.0).toInt()
            lastStatsAt = now
            lastReceivedStatsBytes = received
            lastSentStatsBytes = sent
        }
        return mapOf(
            "downKbps" to downKbps,
            "upKbps" to upKbps,
            "receivedBytes" to received,
            "videoPackets" to videoPackets.get(),
            "videoAgeMs" to if (lastVideoAt.get() == 0L) -1L else now - lastVideoAt.get(),
            "sentBytes" to sent,
        )
    }

    fun setAudioBlocked(blocked: Boolean) {
        relay?.setAudioBlocked(blocked)
    }

    fun setZoom(scale: Float, panX: Float, panY: Float) {
        val boundedScale = scale.coerceIn(1f, 5f)
        view.pivotX = view.width / 2f
        view.pivotY = view.height / 2f
        view.scaleX = boundedScale
        view.scaleY = boundedScale
        val maxX = (boundedScale - 1f) * view.width / 2f
        val maxY = (boundedScale - 1f) * view.height / 2f
        view.translationX = panX.coerceIn(-maxX, maxX)
        view.translationY = panY.coerceIn(-maxY, maxY)
    }

    fun startTalk() {
        if (talkback?.isRunning == true) return
        stopTalk()
        check(talkback == null) { "Previous microphone capture is still stopping." }
        val activeRelay = relay ?: error("Camera relay is not connected.")
        val format = TalkbackFormat.forCamera(activeRelayConfig?.cameraOem)
        Log.i("SmartDoorBellAudio", "talkback format ${format.mime} ${format.sampleRate}Hz")
        previousAudioMode = audioManager.mode
        audioManager.mode = AudioManager.MODE_IN_COMMUNICATION
        try {
            val capture = LiveTalkback(format, activeRelay::sendSpeakerFrame)
            capture.start()
            talkback = capture
        } catch (error: Throwable) {
            audioManager.mode = previousAudioMode ?: AudioManager.MODE_NORMAL
            previousAudioMode = null
            throw error
        }
    }

    fun stopTalk() {
        talkback?.stop()
        if (talkback?.isStopped == true) talkback = null
        previousAudioMode?.let { audioManager.mode = it }
        previousAudioMode = null
    }

    fun captureFrame(result: MethodChannel.Result) {
        val currentSurface = surface
        if (currentSurface == null || !currentSurface.isValid || view.width <= 0 || view.height <= 0) {
            result.error("SCREENSHOT_UNAVAILABLE", "Video frame is not ready.", null)
            return
        }
        val bitmap = view.bitmap
        if (bitmap == null) {
            result.error("SCREENSHOT_UNAVAILABLE", "Video frame is not ready.", null)
            return
        }
        try {
            val directory = File(
                context.getExternalFilesDir(Environment.DIRECTORY_PICTURES),
                "screenshots",
            ).apply { mkdirs() }
            val file = File(directory, "doorbell_${System.currentTimeMillis()}.png")
            FileOutputStream(file).use { out ->
                bitmap.compress(Bitmap.CompressFormat.PNG, 100, out)
            }
            result.success(file.absolutePath)
        } catch (error: Throwable) {
            result.error("SCREENSHOT_FAILED", error.message, null)
        } finally {
            bitmap.recycle()
        }
    }
}
