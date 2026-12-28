package com.appcraft.smartdoorbell1

import android.graphics.Bitmap
import android.content.Context
import android.media.MediaCodec
import android.media.MediaFormat
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.HandlerThread
import android.view.PixelCopy
import android.util.Log
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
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
    var recording: LiveMp4Recorder? = null

    fun startRecording(path: String) {
        if (recording?.path == path) return
        recording?.finish()
        recording = LiveMp4Recorder(File(path))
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
)

class LiveVideoViewFactory : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView = LiveVideoSurface(context)
}

class LiveVideoSurface(private val context: Context) : PlatformView, SurfaceHolder.Callback {
    private val view = SurfaceView(context)
    private var codec: MediaCodec? = null
    private var surface: Surface? = null
    private var cipher: Cipher? = null
    private var audioPlayer: LiveAudioPlayer? = null
    private var talkback: LiveTalkback? = null
    private var mime: String? = null
    private var relay: LiveRelayReceiver? = null
    private val fragmentedNal = ByteArrayOutputStream()
    private val receivedBytes = AtomicLong(0)
    private var lastStatsAt = System.currentTimeMillis()
    private var lastReceivedStatsBytes = 0L
    private var lastSentStatsBytes = 0L
    private var downKbps = 0
    private var upKbps = 0
    private var timestampUs = 0L

    init {
        view.holder.setFixedSize(1920, 1080)
        view.holder.addCallback(this)
        LiveVideoRegistry.current = this
        LiveVideoRegistry.pendingKey?.let { configure(it) }
        LiveVideoRegistry.pendingRelay?.let { startRelay(it) }
    }

    override fun getView() = view
    override fun dispose() { stop(clearConfig = false); if (LiveVideoRegistry.current === this) LiveVideoRegistry.current = null }
    override fun surfaceCreated(holder: SurfaceHolder) {
        surface = holder.surface
        Log.i("SmartDoorBellVideo", "surface created")
        LiveVideoRegistry.pendingKey?.let { configure(it) }
        LiveVideoRegistry.pendingRelay?.let { startRelay(it) }
    }
    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) = Unit
    override fun surfaceDestroyed(holder: SurfaceHolder) {
        surface = null
        stop(clearConfig = false)
    }

    fun configure(key: String) {
        LiveVideoRegistry.pendingKey = key
        if (key.toByteArray(Charsets.UTF_8).size != 16) {
            Log.w("SmartDoorBellVideo", "invalid key length=${key.toByteArray(Charsets.UTF_8).size}")
            return
        }
        val bytes = key.toByteArray(Charsets.UTF_8)
        audioPlayer?.release()
        audioPlayer = LiveAudioPlayer(bytes)
        cipher = Cipher.getInstance("AES/CBC/NoPadding").apply {
            init(Cipher.DECRYPT_MODE, SecretKeySpec(bytes, "AES"), IvParameterSpec(bytes))
        }
        Log.i("SmartDoorBellVideo", "configured decoder key")
    }

    fun startRelay(config: RelayConfig) {
        LiveVideoRegistry.pendingRelay = config
        if (surface == null || cipher == null) {
            Log.i("SmartDoorBellVideo", "relay pending surface=${surface != null} cipher=${cipher != null}")
            return
        }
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
            onAudioPacket = { packet -> audioPlayer?.onPacket(packet) },
            onPacket = { packet -> push(packet) },
        ).also { it.start() }
    }

    fun push(packet: ByteArray) {
        if (packet.size <= 12 || cipher == null || surface == null) {
            return
        }
        receivedBytes.addAndGet(packet.size.toLong())
        val streamType = packet[1].toInt() and 0x7f
        if (streamType != 96 && streamType != 100) return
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
                }
                fragmentedNal.write(payload, 2, payload.size - 2)
                if (flags and 0x40 != 0) fragmentedNal.toByteArray() else null
            }
            24 -> { // STAP-A
                val out = ByteArrayOutputStream(); var index = 1
                while (index + 2 <= payload.size) {
                    val size = ((payload[index].toInt() and 0xff) shl 8) or (payload[index + 1].toInt() and 0xff)
                    index += 2; if (index + size > payload.size) break
                    out.write(byteArrayOf(0, 0, 0, 1)); out.write(payload, index, size); index += size
                }; out.toByteArray()
            }
            else -> byteArrayOf(0, 0, 0, 1) + payload
        }
    }

    private fun queueNal(nal: ByteArray) {
        try {
            if (codec == null) {
                val codecMime = mime ?: return
                Log.i("SmartDoorBellVideo", "starting codec mime=$codecMime")
                codec = MediaCodec.createDecoderByType(codecMime).apply {
                    configure(MediaFormat.createVideoFormat(codecMime, 1920, 1080), surface, null, 0); start()
                }
            }
            val decoder = codec ?: return
            val index = decoder.dequeueInputBuffer(0)
            if (index >= 0) {
                decoder.getInputBuffer(index)?.apply { clear(); put(nal) }
                decoder.queueInputBuffer(index, 0, nal.size, timestampUs, 0); timestampUs += 33333
            }
            val info = MediaCodec.BufferInfo(); var output = decoder.dequeueOutputBuffer(info, 0)
            while (output >= 0) { decoder.releaseOutputBuffer(output, true); output = decoder.dequeueOutputBuffer(info, 0) }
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
            }
            fragmentedNal.write(payload, 3, payload.size - 3)
            if (flags and 0x40 != 0) fragmentedNal.toByteArray() else null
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
        audioPlayer?.release()
        audioPlayer = null
        if (clearConfig) {
            LiveVideoRegistry.pendingRelay = null
            LiveVideoRegistry.pendingKey = null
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
            "sentBytes" to sent,
        )
    }

    fun setAudioBlocked(blocked: Boolean) {
        relay?.setAudioBlocked(blocked)
    }

    fun startTalk() {
        if (talkback != null) return
        val activeRelay = relay ?: error("Camera relay is not connected.")
        talkback = LiveTalkback(activeRelay::sendSpeakerFrame).also { it.start() }
    }

    fun stopTalk() {
        talkback?.stop()
        talkback = null
    }

    fun captureFrame(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            result.error("SCREENSHOT_UNSUPPORTED", "PixelCopy requires Android O or newer.", null)
            return
        }
        val currentSurface = surface
        if (currentSurface == null || !currentSurface.isValid || view.width <= 0 || view.height <= 0) {
            result.error("SCREENSHOT_UNAVAILABLE", "Video frame is not ready.", null)
            return
        }
        val bitmap = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
        val thread = HandlerThread("SmartDoorBellScreenshot").apply { start() }
        PixelCopy.request(view, bitmap, { copyResult ->
            try {
                if (copyResult != PixelCopy.SUCCESS) {
                    result.error("SCREENSHOT_FAILED", "PixelCopy failed: $copyResult", null)
                    return@request
                }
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
                thread.quitSafely()
            }
        }, Handler(thread.looper))
    }
}
