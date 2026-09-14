package com.appcraft.smartdoorbell1

import android.os.Handler
import android.os.Looper
import android.util.Log
import com.camtro.doorbell.p2p.P2PSession
import io.flutter.plugin.common.MethodChannel

class NativeP2pBridge(private val channel: MethodChannel) {
    private val main = Handler(Looper.getMainLooper())
    private var session: P2PSession? = null
    private var listener: P2PSession.P2PClientCall? = null
    private var connectedPeer: String? = null
    private var packetCount = 0

    fun start(
        clientId: String,
        p2pServer: String,
        p2pPort: Int,
        stunServer: String,
        stunPort: Int,
        encrypt: Boolean,
    ) {
        stop()
        Log.i(
            "SmartDoorBellP2P",
            "start client=$clientId p2p=$p2pServer:$p2pPort stun=$stunServer:$stunPort encrypt=$encrypt",
        )
        val nextSession = P2PSession()
        val nextListener = object : P2PSession.P2PClientCall {
            override fun p2pConnected(peer: String?, direct: Boolean) {
                connectedPeer = peer
                Log.i("SmartDoorBellP2P", "connected peer=$peer direct=$direct")
                main.post {
                    channel.invokeMethod(
                        "state",
                        mapOf("event" to "connected", "peer" to peer, "direct" to direct),
                    )
                }
            }

            override fun p2pReceiveDataCall(peer: String?, data: ByteArray?, length: Int) {
                if (data == null || length <= 0) return
                val packetLength = minOf(length, data.size)
                val packet = data.copyOf(packetLength)
                packetCount += 1
                if (packetCount <= 5 || packetCount % 100 == 0) {
                    Log.i("SmartDoorBellP2P", "packet #$packetCount peer=$peer length=$packetLength")
                }
                main.post {
                    LiveVideoRegistry.current?.push(packet)
                    channel.invokeMethod("packet", packet)
                }
            }
        }
        nextSession.setEncrypt(encrypt)
        nextSession.loginP2P(clientId, p2pServer, p2pPort, stunServer, stunPort)
        nextSession.addListener(nextListener)
        session = nextSession
        listener = nextListener
        packetCount = 0
    }

    fun connect(cameraId: String) {
        connectedPeer = cameraId
        val currentSession = session ?: return
        Log.i("SmartDoorBellP2P", "connect peer=$cameraId")
        try {
            currentSession.disconnectToPeer(cameraId)
        } catch (_: Throwable) {
        }
        currentSession.connectToPeer(cameraId)
    }

    fun stop() {
        val currentSession = session
        val currentListener = listener
        val peer = connectedPeer
        if (currentSession != null) {
            try {
                if (peer != null) currentSession.disconnectToPeer(peer)
            } catch (_: Throwable) {
            }
            try {
                if (currentListener != null) currentSession.removeListener(currentListener)
            } catch (_: Throwable) {
            }
            try {
                currentSession.logoutP2P()
            } catch (_: Throwable) {
            }
        }
        session = null
        listener = null
        connectedPeer = null
    }
}
