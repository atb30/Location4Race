package com.track4race.location4race

import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

/**
 * Control de sensores desde Track4Race (igual que en iPhone): manda el estado
 * de los sensores y recoge las órdenes del equipo (buscar, vincular, olvidar).
 */
class RemoteControl(private val sensors: SensorHub, private val tracker: Tracker) {
    private val main = Handler(Looper.getMainLooper())
    private val net = Executors.newSingleThreadExecutor()
    private val acks = mutableListOf<String>()
    private var lastSync = 0L
    private var fastUntil = 0L
    private var inFlight = false

    /** null hasta la primera respuesta; false si el reloj no está dado de alta. */
    var isAuthorized: Boolean? = null
        private set
    var notice: String? = null
        private set

    fun tick() {
        val now = SystemClock.elapsedRealtime()
        val busy = sensors.isScanning || now < fastUntil || acks.isNotEmpty()
        val interval = if (isAuthorized == false) 300_000 else if (busy) 3_000 else 12_000
        if (lastSync != 0L && now - lastSync < interval) return
        if (inFlight) return
        lastSync = now
        val sentAcks = acks.toList()
        val payload = sensors.remoteReport().apply {
            put("device", tracker.deviceId)
            put("ack", JSONArray(sentAcks))
            put("tracking", tracker.isTracking)
            put("queued", tracker.pendingCount)
            tracker.oldestPendingMillis?.let { put("oldestQueued", it) }
            put("appVersion", "android-" + BuildConfig.VERSION_NAME)
        }.toString()
        inFlight = true
        net.execute {
            val result = runCatching { post(payload) }.getOrNull()
            main.post {
                inFlight = false
                if (result == null) return@post
                val (status, body) = result
                if (status == 404) { isAuthorized = false; return@post }
                if (status !in 200..299) return@post
                isAuthorized = true
                acks.removeAll(sentAcks)
                val commands = runCatching { JSONObject(body).optJSONArray("commands") }.getOrNull() ?: JSONArray()
                for (i in 0 until commands.length()) apply(commands.getJSONObject(i))
            }
        }
    }

    private fun post(payload: String): Pair<Int, String> {
        val connection = URL(BuildConfig.API_BASE + "api/l4r/sensors").openConnection() as HttpURLConnection
        return try {
            connection.requestMethod = "POST"
            connection.connectTimeout = 8000
            connection.readTimeout = 8000
            connection.doOutput = true
            connection.setRequestProperty("Content-Type", "application/json")
            connection.outputStream.use { it.write(payload.toByteArray()) }
            val status = connection.responseCode
            val body = (if (status in 200..299) connection.inputStream else connection.errorStream)
                ?.bufferedReader()?.use { it.readText() } ?: ""
            status to body
        } finally {
            connection.disconnect()
        }
    }

    private fun apply(command: JSONObject) {
        val id = command.optString("id")
        if (id.isNotEmpty()) acks += id
        fastUntil = SystemClock.elapsedRealtime() + 60_000
        val ids = command.optJSONArray("sensorIds")?.let { a -> (0 until a.length()).map { a.getString(it) } } ?: emptyList()
        when (command.optString("action")) {
            "scan" -> { notice = "Tu equipo está buscando sensores desde Track4Race."; sensors.startScan(25_000) }
            "stopScan" -> sensors.stopScan()
            "pair" -> { notice = "Tu equipo ha conectado un sensor desde Track4Race."; ids.forEach(sensors::connect) }
            "pairBest" -> { notice = "Tu equipo ha conectado tus sensores desde Track4Race."; sensors.connectBest() }
            "forget" -> { notice = "Tu equipo ha quitado un sensor desde Track4Race."; ids.forEach(sensors::forget) }
            "forgetAll" -> { notice = "Tu equipo ha quitado tus sensores desde Track4Race."; sensors.forgetAll() }
        }
    }
}
