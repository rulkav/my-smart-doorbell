package com.appcraft.smartdoorbell1

import android.Manifest
import android.content.pm.PackageManager
import androidx.annotation.NonNull
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.platform.PlatformViewRegistry

class MainActivity : FlutterActivity() {
    private val channel = "flavor_channel"
    private val liveChannel = "smart_doorbell/live_video"
    private val p2pChannel = "smart_doorbell/p2p"
    private var p2pBridge: NativeP2pBridge? = null
    private var audioPermissionResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(@NonNull flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channel)
            .setMethodCallHandler { call, result ->
                if (call.method == "getFlavor") result.success(BuildConfig.FLAVOR)
                else result.notImplemented()
            }
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "smart_doorbell/live_video",
            LiveVideoViewFactory(),
        )
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, liveChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "configure" -> {
                        val key = call.argument<String>("key") ?: ""
                        LiveVideoRegistry.pendingKey = key
                        LiveVideoRegistry.current?.configure(key)
                        val relayConfig = RelayConfig(
                            call.argument<String>("clientId") ?: "",
                            call.argument<String>("cameraId") ?: "",
                            call.argument<String>("relayHost") ?: "",
                            call.argument<Int>("videoPort") ?: 0,
                            call.argument<Int>("audioPort") ?: 0,
                            call.argument<Int>("speakPort") ?: 0,
                            call.argument<Boolean>("useKcp") ?: false,
                            call.argument<String>("cameraOem"),
                        )
                        LiveVideoRegistry.pendingRelay = relayConfig
                        LiveVideoRegistry.current?.startRelay(relayConfig)
                        result.success(null)
                    }
                    "packet" -> {
                        val bytes = call.argument<ByteArray>("data")
                        if (bytes != null) LiveVideoRegistry.current?.push(bytes)
                        result.success(null)
                    }
                    "stop" -> {
                        LiveVideoRegistry.pendingRelay = null
                        LiveVideoRegistry.pendingKey = null
                        LiveVideoRegistry.talkRequested = false
                        LiveVideoRegistry.audioBlocked = false
                        LiveVideoRegistry.current?.stop()
                        result.success(null)
                    }
                    "stats" -> result.success(
                        LiveVideoRegistry.current?.stats() ?: mapOf(
                            "downKbps" to 0,
                            "upKbps" to 0,
                            "receivedBytes" to 0L,
                            "videoPackets" to 0L,
                            "videoAgeMs" to -1L,
                            "sentBytes" to 0L,
                        )
                    )
                    "setAudioBlocked" -> {
                        val blocked = call.argument<Boolean>("blocked") ?: false
                        LiveVideoRegistry.audioBlocked = blocked
                        LiveVideoRegistry.current?.setAudioBlocked(blocked)
                        result.success(null)
                    }
                    "setZoom" -> {
                        LiveVideoRegistry.current?.setZoom(
                            (call.argument<Double>("scale") ?: 1.0).toFloat(),
                            (call.argument<Double>("panX") ?: 0.0).toFloat(),
                            (call.argument<Double>("panY") ?: 0.0).toFloat(),
                        )
                        result.success(null)
                    }
                    "ensureAudioPermission" -> {
                        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
                            result.success(null)
                        } else if (audioPermissionResult != null) {
                            result.error("PERMISSION_BUSY", "Microphone permission request is already open.", null)
                        } else {
                            audioPermissionResult = result
                            requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), 701)
                        }
                    }
                    "startTalk" -> {
                        try {
                            if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
                                result.error("MICROPHONE_DENIED", "Microphone permission is required.", null)
                            } else {
                                val view = LiveVideoRegistry.current
                                    ?: error("Live video view is not available.")
                                view.startTalk()
                                LiveVideoRegistry.talkRequested = true
                                result.success(null)
                            }
                        } catch (error: Throwable) {
                            LiveVideoRegistry.talkRequested = false
                            result.error("TALKBACK_FAILED", error.message, null)
                        }
                    }
                    "stopTalk" -> {
                        LiveVideoRegistry.talkRequested = false
                        LiveVideoRegistry.current?.stopTalk()
                        result.success(null)
                    }
                    "screenshot" -> {
                        val view = LiveVideoRegistry.current
                        if (view == null) result.error("NO_VIDEO", "Live video view is not available.", null)
                        else view.captureFrame(result)
                    }
                    "startRecording" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrBlank()) result.error("INVALID_PATH", "Recording path is required.", null)
                        else {
                            LiveVideoRegistry.startRecording(path, call.argument<Boolean>("recordAudio") ?: true)
                            result.success(null)
                        }
                    }
                    "stopRecording" -> result.success(LiveVideoRegistry.stopRecording())
                    else -> result.notImplemented()
                }
            }
        val p2pMethodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, p2pChannel)
        p2pBridge = NativeP2pBridge(p2pMethodChannel)
        p2pMethodChannel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "start" -> {
                        p2pBridge?.start(
                            call.argument<String>("clientId") ?: "",
                            call.argument<String>("p2pServer") ?: "47.107.28.145",
                            call.argument<Int>("p2pPort") ?: 9003,
                            call.argument<String>("stunServer") ?: "47.91.164.241",
                            call.argument<Int>("stunPort") ?: 17051,
                            call.argument<Boolean>("encrypt") ?: false,
                        )
                        result.success(null)
                    }
                    "connect" -> {
                        p2pBridge?.connect(call.argument<String>("cameraId") ?: "")
                        result.success(null)
                    }
                    "stop" -> {
                        p2pBridge?.stop()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (error: Throwable) {
                result.error("P2P_ERROR", error.message, null)
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 701) {
            val result = audioPermissionResult
            audioPermissionResult = null
            if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) result?.success(null)
            else result?.error("MICROPHONE_DENIED", "Microphone permission was denied.", null)
        }
    }
}
