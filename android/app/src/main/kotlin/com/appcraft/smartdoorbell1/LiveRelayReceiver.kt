package com.appcraft.smartdoorbell1

import android.util.Log
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.security.MessageDigest
import java.util.concurrent.ThreadLocalRandom
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import kotlin.concurrent.thread

class LiveRelayReceiver(
    private val clientId: String,
    private val cameraId: String,
    private val host: String,
    private val videoPort: Int,
    private val audioPort: Int,
    private val speakPort: Int,
    private val useKcp: Boolean,
    private val onAudioPacket: (ByteArray) -> Unit,
    private val onPacket: (ByteArray) -> Unit,
) {
    private val running = AtomicBoolean(false)
    private val audioBlocked = AtomicBoolean(false)
    val sentBytes = AtomicLong(0)
    private var videoSocket: DatagramSocket? = null
    private var audioSocket: DatagramSocket? = null
    private var speakSocket: DatagramSocket? = null
    private var speakerAudioSocket: DatagramSocket? = null
    private var speakSequence = 1
    private var speakTimestamp = 0

    fun start() {
        stop()
        if (clientId.isBlank() || cameraId.isBlank() || host.isBlank() || videoPort <= 0) return
        running.set(true)
        if (audioPort > 0) {
            startAudioSync()
        }
        if (speakPort > 0) {
            speakerAudioSocket = DatagramSocket()
            startHeartbeat()
        }
        thread(name = "SmartDoorBellRelay", isDaemon = true) {
            val address = InetAddress.getByName(host)
            val nextSocket = DatagramSocket().apply { soTimeout = 100 }
            videoSocket = nextSocket
            var lastSync = 0L
            var packetCount = 0
            val buffer = ByteArray(1600)
            Log.i("SmartDoorBellRelay", "start host=$host videoPort=$videoPort useKcp=$useKcp")
            while (running.get()) {
                val now = System.currentTimeMillis()
                if (now - lastSync >= 2000) {
                    sendSync(nextSocket, address, videoPort, 1)
                    lastSync = now
                }
                try {
                    val packet = DatagramPacket(buffer, buffer.size)
                    nextSocket.receive(packet)
                    if (packet.length > 0) {
                        val bytes = unmask(packet.data.copyOf(packet.length))
                        packetCount += 1
                        if (packetCount <= 5 || packetCount % 100 == 0) {
                            Log.i(
                                "SmartDoorBellRelay",
                                "packet #$packetCount length=${packet.length} head=${bytes.headHex()} ascii=${bytes.safeAscii()}",
                            )
                        }
                        onPacket(bytes)
                    }
                } catch (_: java.net.SocketTimeoutException) {
                } catch (error: Throwable) {
                    if (running.get()) Log.w("SmartDoorBellRelay", "receive failed", error)
                }
            }
            try {
                nextSocket.close()
            } catch (_: Throwable) {
            }
        }
    }

    fun stop() {
        running.set(false)
        try {
            videoSocket?.close()
        } catch (_: Throwable) {
        }
        try {
            audioSocket?.close()
        } catch (_: Throwable) {
        }
        try {
            speakSocket?.close()
        } catch (_: Throwable) {
        }
        try {
            speakerAudioSocket?.close()
        } catch (_: Throwable) {
        }
        videoSocket = null
        audioSocket = null
        speakSocket = null
        speakerAudioSocket = null
    }

    fun setAudioBlocked(blocked: Boolean) {
        audioBlocked.set(blocked)
    }

    fun sendSpeakerFrame(frame: ByteArray, payloadType: Int) {
        val socket = speakerAudioSocket ?: return
        if (!running.get() || frame.isEmpty()) return
        val packet = ByteArray(frame.size + 12)
        packet[0] = 0x80.toByte()
        packet[1] = (0x80 or payloadType).toByte()
        packet[2] = (speakSequence ushr 8).toByte()
        packet[3] = speakSequence.toByte()
        for (index in 0..3) packet[4 + index] = (speakTimestamp ushr (index * 8)).toByte()
        val source = ThreadLocalRandom.current().nextInt()
        for (index in 0..3) packet[8 + index] = (source ushr (index * 8)).toByte()
        frame.copyInto(packet, 12)
        try {
            socket.send(DatagramPacket(packet, packet.size, InetAddress.getByName(host), speakPort))
            sentBytes.addAndGet(packet.size.toLong())
            speakSequence = (speakSequence + 1) and 0xffff
            speakTimestamp += 320
        } catch (error: Throwable) {
            if (running.get()) Log.w("SmartDoorBellAudio", "microphone send failed", error)
        }
    }

    private fun startAudioSync() {
        thread(name = "SmartDoorBellRelayAudio", isDaemon = true) {
            val address = InetAddress.getByName(host)
            val nextSocket = DatagramSocket().apply { soTimeout = 100 }
            audioSocket = nextSocket
            var lastSync = 0L
            var audioPackets = 0
            val buffer = ByteArray(1600)
            Log.i("SmartDoorBellRelay", "start audio host=$host audioPort=$audioPort")
            while (running.get()) {
                val now = System.currentTimeMillis()
                if (now - lastSync >= 2000) {
                    sendSync(nextSocket, address, audioPort, 2)
                    lastSync = now
                }
                try {
                    val packet = DatagramPacket(buffer, buffer.size)
                    nextSocket.receive(packet)
                    if (packet.length > 0) {
                        val bytes = unmask(packet.data.copyOf(packet.length))
                        if (bytes.size > 12 && (bytes[0].toInt() and 0xff) == 0x80) {
                            audioPackets += 1
                        }
                        if (audioPackets in 1..5 && bytes.size > 12 && (bytes[0].toInt() and 0xff) == 0x80) {
                            Log.i("SmartDoorBellRelay", "audio packet #$audioPackets length=${bytes.size} head=${bytes.headHex()}")
                        }
                        if (!audioBlocked.get()) onAudioPacket(bytes)
                    }
                } catch (_: java.net.SocketTimeoutException) {
                } catch (error: Throwable) {
                    if (running.get()) Log.w("SmartDoorBellRelay", "audio receive failed", error)
                }
            }
            try {
                nextSocket.close()
            } catch (_: Throwable) {
            }
        }
    }

    private fun startHeartbeat() {
        thread(name = "SmartDoorBellRelayHeartbeat", isDaemon = true) {
            val address = InetAddress.getByName(host)
            val nextSocket = DatagramSocket().apply { soTimeout = 100 }
            speakSocket = nextSocket
            var lastHeartbeat = 0L
            val buffer = ByteArray(1600)
            Log.i("SmartDoorBellRelay", "start heartbeat host=$host speakPort=$speakPort")
            while (running.get()) {
                val now = System.currentTimeMillis()
                if (now - lastHeartbeat >= 5000) {
                    sendHeartbeat(nextSocket, address, speakPort)
                    lastHeartbeat = now
                }
                try {
                    val packet = DatagramPacket(buffer, buffer.size)
                    nextSocket.receive(packet)
                    if (packet.length > 0) {
                        Log.d(
                            "SmartDoorBellRelay",
                            "heartbeat response ${unmask(packet.data.copyOf(packet.length)).safeAscii()}",
                        )
                    }
                } catch (_: java.net.SocketTimeoutException) {
                } catch (error: Throwable) {
                    if (running.get()) Log.w("SmartDoorBellRelay", "heartbeat receive failed", error)
                }
            }
            try {
                nextSocket.close()
            } catch (_: Throwable) {
            }
        }
    }

    private fun sendSync(socket: DatagramSocket, address: InetAddress, port: Int, from: Int) {
        val key = "0" + md5("eead%Hb27Zf\$v#vG${clientId}sync")
        val kcp = if (useKcp) ""","kcp_enable":1""" else ""
        val json =
            """{"cmd":"sync","udid":"$clientId","peer":"$cameraId","ad_type":"udp","from":$from$kcp,"k":"$key"}"""
        val bytes = mask(json.toByteArray(Charsets.UTF_8))
        socket.send(DatagramPacket(bytes, bytes.size, address, port))
        sentBytes.addAndGet(bytes.size.toLong())
        Log.d("SmartDoorBellRelay", "sync sent from=$from port=$port")
    }

    private fun sendHeartbeat(socket: DatagramSocket, address: InetAddress, port: Int) {
        val json =
            """{"cmd":"rdsession-heartbeat","udid":"$clientId","peer":"$cameraId","ad_type":"udp","net_mode":1,"speed":0,"packet_loss":0}"""
        val bytes = mask(json.toByteArray(Charsets.UTF_8))
        socket.send(DatagramPacket(bytes, bytes.size, address, port))
        sentBytes.addAndGet(bytes.size.toLong())
        Log.d("SmartDoorBellRelay", "heartbeat sent port=$port")
    }

    private fun mask(payload: ByteArray): ByteArray {
        val result = ByteArray(payload.size + 12)
        result[0] = 0x90.toByte()
        payload.forEachIndexed { index, byte ->
            result[index + 12] = (byte.toInt() xor xorKey[index % xorKey.size].toInt()).toByte()
        }
        return result
    }

    private fun unmask(packet: ByteArray): ByteArray {
        if (packet.isEmpty() || packet[0] != 0x90.toByte() || packet.size <= 12) {
            return packet
        }
        val result = ByteArray(packet.size - 12)
        for (index in result.indices) {
            result[index] = (packet[index + 12].toInt() xor xorKey[index % xorKey.size].toInt()).toByte()
        }
        return result
    }

    private fun md5(value: String): String {
        val digest = MessageDigest.getInstance("MD5").digest(value.toByteArray(Charsets.UTF_8))
        return digest.joinToString("") { "%02x".format(it) }
    }

    private fun ByteArray.headHex(): String =
        take(16).joinToString(" ") { "%02x".format(it) }

    private fun ByteArray.safeAscii(): String =
        take(80).map { byte ->
            val value = byte.toInt() and 0xff
            if (value in 32..126) value.toChar() else '.'
        }.joinToString("")

    companion object {
        private val xorKey = "jq_Q#`@Ui{&Nx:1HVMrvw\$zKT[GX<9Wg".toByteArray(Charsets.UTF_8)
    }
}
