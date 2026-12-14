package com.track4race.location4race

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.concurrent.Executors

/**
 * Seguimiento: GPS, informes cada 2 s (10 s parado) con las medias de los
 * sensores, cola sin cobertura guardada en el reloj y envío a Traccar. Igual
 * que la app de iPhone. Todo en el hilo principal salvo el envío HTTP.
 */
class Tracker(private val context: Context, private val sensors: SensorHub) {
    private val main = Handler(Looper.getMainLooper())
    private val prefs = context.getSharedPreferences("tracking", Context.MODE_PRIVATE)
    private val net = Executors.newSingleThreadExecutor()
    private val queueFile = File(context.filesDir, "pending-reports.json")
    private val locationManager = context.getSystemService(Context.LOCATION_SERVICE) as LocationManager

    val deviceId: String = prefs.getString("deviceId", null)?.takeIf(DeviceIdentifier::isValid)
        ?: DeviceIdentifier.make().also { prefs.edit().putString("deviceId", it).apply() }

    private val queue = ReportQueue(7200, ReportQueue.parse(runCatching { queueFile.readText() }.getOrNull()))
    var isTracking = false
        private set
    var isMoving = false
        private set
    var message = if (queue.isEmpty()) "Listo para iniciar" else "${queue.size} posiciones pendientes de enviar"
        private set
    var lastReportAt: Long? = null
        private set
    var lastFix: Location? = null
        private set
    val pendingCount get() = queue.size

    private var lastAttempt = 0L
    private var sending = false
    private var retryNotBefore = 0L
    private var lastPersist = 0L
    private var persistedCount = queue.size

    var wantsTracking: Boolean
        get() = prefs.getBoolean("wantsTracking", false)
        private set(value) { prefs.edit().putBoolean("wantsTracking", value).apply() }

    /** Inicio de la actividad en curso (segundos Unix), 0 parado. */
    var session: Long
        get() = prefs.getLong("session", 0)
        private set(value) { prefs.edit().putLong("session", value).apply() }

    /** Solo para las capturas de la documentación: salida en marcha de ejemplo. */
    fun docsDemo() {
        isTracking = true
        session = System.currentTimeMillis() / 1000 - 3725
        message = "Enviando posición"
        val h = android.os.Handler(android.os.Looper.getMainLooper())
        h.post(object : Runnable { override fun run() { lastReportAt = System.currentTimeMillis() - 1000; h.postDelayed(this, 1000) } })
    }

    fun hasLocationPermission() =
        context.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED

    val isGpsEnabled get() = runCatching { locationManager.isProviderEnabled(LocationManager.GPS_PROVIDER) }.getOrDefault(false)

    private val listener = object : LocationListener {
        override fun onLocationChanged(location: Location) = onLocation(location)
        @Deprecated("Android < 10") override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
        override fun onProviderEnabled(provider: String) {}
        override fun onProviderDisabled(provider: String) { message = "Activa el GPS del reloj" }
    }

    /** Lo llama el servicio al arrancar (también tras reiniciar la app). */
    @SuppressLint("MissingPermission")
    fun onServiceStarted() {
        if (!wantsTracking || session == 0L) session = System.currentTimeMillis() / 1000
        wantsTracking = true
        if (!hasLocationPermission()) {
            message = "Falta el permiso de ubicación"
            return
        }
        try {
            locationManager.requestLocationUpdates(LocationManager.GPS_PROVIDER, 1000L, 0f, listener, Looper.getMainLooper())
            isTracking = true
            sensors.startWatchHeartRate()
            message = "Buscando señal GPS…"
        } catch (e: Exception) {
            message = "No se pudo usar el GPS: ${e.message}"
        }
    }

    fun onServiceStopped() {
        runCatching { locationManager.removeUpdates(listener) }
        sensors.stopWatchHeartRate()
        isTracking = false
    }

    /** Detener desde la pantalla: lo pendiente se sigue enviando. */
    fun stop() {
        wantsTracking = false
        session = 0
        onServiceStopped()
        isMoving = false
        lastAttempt = 0
        persist(force = true)
        message = if (queue.isEmpty()) "Seguimiento detenido" else "Seguimiento detenido · enviando ${queue.size} pendientes"
        pump()
    }

    private fun onLocation(location: Location) {
        lastFix = location
        if (!isTracking) return
        val now = System.currentTimeMillis()
        val speed = if (location.hasSpeed()) location.speed.toDouble() else -1.0
        isMoving = MotionPolicy.isMoving(maxOf(0.0, speed), isMoving)
        if (location.hasAccuracy() && location.accuracy > 100) return
        val interval = MotionPolicy.intervalSeconds(isMoving) * 1000
        if (lastAttempt != 0L && now - lastAttempt < interval - 250) return
        lastAttempt = now
        if (queue.isEmpty() && !sending) retryNotBefore = 0
        // Siempre vacía las medias para no mezclar una parada con lo siguiente.
        val averaged = sensors.reportTelemetry(now)
        queue.push(
            Report(
                location.latitude, location.longitude, location.time,
                if (location.hasAltitude()) location.altitude else 0.0,
                if (location.hasAccuracy()) location.accuracy.toDouble() else 0.0,
                speed,
                if (location.hasBearing()) location.bearing.toDouble() else -1.0,
                if (isMoving) averaged else Telemetry(),
                session,
            ),
        )
        persist()
        pump()
    }

    /** Reintenta lo pendiente (también después de detener o de reabrir la app). */
    fun flushPending() = pump()

    private fun pump() {
        if (sending || queue.isEmpty() || System.currentTimeMillis() < retryNotBefore) return
        val report = queue.popNewest() ?: return
        sending = true
        net.execute {
            val status = runCatching { send(report) }.getOrDefault(-1)
            main.post { finished(report, status) }
        }
    }

    private fun finished(report: Report, status: Int) {
        sending = false
        when {
            status in 200..299 -> {
                lastReportAt = System.currentTimeMillis()
                persist()
                message = when {
                    !isTracking && queue.isEmpty() -> "Seguimiento detenido · todo enviado"
                    !isTracking -> "Seguimiento detenido · enviando ${queue.size} pendientes"
                    queue.size > 1 -> "Posición enviada · recuperando ${queue.size} pendientes"
                    else -> "Posición enviada · cada ${MotionPolicy.intervalSeconds(isMoving)} s"
                }
                pump()
            }
            status == 400 || status == 404 -> {
                queue.clear()
                persist(force = true)
                message = "Este reloj todavía no está autorizado en Track4Race"
            }
            else -> {
                queue.restore(report)
                persist()
                retryNotBefore = System.currentTimeMillis() + 3000
                message = "Sin conexión · ${queue.size} pendientes"
            }
        }
    }

    /** Envío OsmAnd a Traccar; devuelve el código HTTP. */
    private fun send(report: Report): Int {
        val query = report.queryParameters(deviceId).joinToString("&") { (k, v) ->
            "${URLEncoder.encode(k, "UTF-8")}=${URLEncoder.encode(v, "UTF-8")}"
        }
        val url = URL(BuildConfig.OSMAND_ENDPOINT + "?" + query)
        val connection = url.openConnection() as HttpURLConnection
        return try {
            connection.connectTimeout = 5000
            connection.readTimeout = 5000
            connection.useCaches = false
            connection.responseCode
        } finally {
            connection.disconnect()
        }
    }

    /** Guarda la cola como mucho cada 15 s (y al vaciarse o si se fuerza). */
    private fun persist(force: Boolean = false) {
        val now = System.currentTimeMillis()
        if (queue.isEmpty()) {
            if (persistedCount == 0) return
        } else if (!force && now - lastPersist < 15_000) {
            return
        }
        lastPersist = now
        persistedCount = queue.size
        val snapshot = if (queue.isEmpty()) null else queue.toJson()
        net.execute {
            runCatching {
                if (snapshot == null) queueFile.delete() else {
                    val tmp = File(queueFile.parentFile, queueFile.name + ".tmp")
                    tmp.writeText(snapshot)
                    tmp.renameTo(queueFile)
                }
            }
        }
    }
}
