package com.track4race.location4race

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.os.VibrationEffect
import android.os.Vibrator
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Botón lateral del reloj:
 *  - DOS pulsaciones rápidas → alerta a Track for Race (pinchazo, caída…),
 *    con 5 s para cancelarla en pantalla.
 *  - Mantenerlo pulsado → se suelta la app fijada para que salga el menú de apagar.
 *
 * El botón de encendido no llega a las apps: se detecta por los
 * encendidos/apagados de pantalla que provoca cada pulsación.
 */
class RiderAlert(private val app: L4RApp) {
    enum class State { IDLE, COUNTDOWN, SENDING, SENT, SEEN }

    @Volatile var state = State.IDLE; private set
    var countdownEndsAt = 0L; private set
    var onChange: (() -> Unit)? = null

    private val main = Handler(Looper.getMainLooper())
    private val net = Executors.newSingleThreadExecutor()
    private val toggles = ArrayDeque<Long>()
    private var cooldownUntil = 0L
    private var alertId = ""

    /** En la prueba de botones no salta la alerta. */
    @Volatile var suppressed = false

    /** Cuando se mantiene pulsado el botón (menú de apagar): la pantalla lo atiende. */
    var onPowerMenu: (() -> Unit)? = null

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(ctx: Context, intent: Intent) {
            when (intent.action) {
                Intent.ACTION_SCREEN_ON, Intent.ACTION_SCREEN_OFF -> onToggle()
                Intent.ACTION_CLOSE_SYSTEM_DIALOGS ->
                    if (intent.getStringExtra("reason") == "globalactions") main.post { onPowerMenu?.invoke() }
            }
        }
    }

    fun start() {
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_CLOSE_SYSTEM_DIALOGS)
        }
        if (Build.VERSION.SDK_INT >= 33) app.registerReceiver(receiver, filter, Context.RECEIVER_EXPORTED)
        else app.registerReceiver(receiver, filter)
    }

    private fun onToggle() {
        val now = SystemClock.elapsedRealtime()
        // Solo con el seguimiento iniciado (en carrera).
        if (suppressed || !app.tracker.isTracking) return
        if (now < cooldownUntil || state != State.IDLE && state != State.SENT && state != State.SEEN) return
        toggles.addLast(now)
        while (toggles.isNotEmpty() && now - toggles.first() > 1500) toggles.removeFirst()
        if (toggles.size >= 2) {
            toggles.clear()
            cooldownUntil = now + 20_000 // la propia pantalla de la alerta enciende el reloj
            begin()
        }
    }

    private fun begin() {
        state = State.COUNTDOWN
        countdownEndsAt = System.currentTimeMillis() + 5000
        vibrate(longArrayOf(0, 400, 150, 400))
        app.startActivity(Intent(app, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .putExtra(MainActivity.EXTRA_ALERT, true))
        main.postDelayed(fire, 5000)
        onChange?.invoke()
    }

    /** Botón rojo mantenido 3 s: se envía ya, sin cuenta atrás (ya ha sido a propósito). */
    fun sendNow() {
        if (state == State.SENDING) return
        main.removeCallbacks(fire)
        state = State.COUNTDOWN
        vibrate(longArrayOf(0, 500))
        main.post(fire)
    }

    fun cancel() {
        if (state != State.COUNTDOWN) return
        main.removeCallbacks(fire)
        state = State.IDLE
        vibrate(longArrayOf(0, 80))
        onChange?.invoke()
    }

    private val fire = Runnable {
        if (state != State.COUNTDOWN) return@Runnable
        state = State.SENDING
        alertId = UUID.randomUUID().toString()
        onChange?.invoke()
        send(attempt = 0)
    }

    /** Se reintenta cada 10 s hasta que llega; luego se mira si alguien la ha visto. */
    private fun send(attempt: Int) {
        val fix = app.tracker.lastFix
        val payload = JSONObject()
            .put("device", app.tracker.deviceId)
            .put("id", alertId)
            .put("at", System.currentTimeMillis())
            .apply { if (fix != null) { put("lat", fix.latitude); put("lng", fix.longitude) } }
        net.execute {
            val ok = runCatching { post(payload) }.getOrNull()?.optBoolean("received") == true
            main.post {
                if (ok) {
                    state = State.SENT
                    vibrate(longArrayOf(0, 150, 100, 150))
                    onChange?.invoke()
                    main.postDelayed({ checkSeen(0) }, 15_000)
                } else if (attempt < 360) {
                    main.postDelayed({ send(attempt + 1) }, 10_000)
                }
            }
        }
    }

    private fun checkSeen(attempt: Int) {
        if (state != State.SENT || attempt > 60) return
        val payload = JSONObject().put("device", app.tracker.deviceId).put("id", alertId).put("check", true)
        net.execute {
            val seen = runCatching { post(payload) }.getOrNull()?.optBoolean("seen") == true
            main.post {
                if (seen) { state = State.SEEN; vibrate(longArrayOf(0, 600)); onChange?.invoke() }
                else main.postDelayed({ checkSeen(attempt + 1) }, 15_000)
            }
        }
    }

    fun dismiss() {
        if (state == State.SENT || state == State.SEEN) { state = State.IDLE; onChange?.invoke() }
    }

    private fun post(payload: JSONObject): JSONObject {
        val c = URL(BuildConfig.API_BASE + "api/l4r/alert").openConnection() as HttpURLConnection
        try {
            c.requestMethod = "POST"; c.connectTimeout = 8000; c.readTimeout = 8000; c.doOutput = true
            c.setRequestProperty("Content-Type", "application/json")
            c.outputStream.use { it.write(payload.toString().toByteArray()) }
            val body = (if (c.responseCode in 200..299) c.inputStream else c.errorStream)?.bufferedReader()?.use { it.readText() } ?: "{}"
            return JSONObject(body)
        } finally { c.disconnect() }
    }

    private fun vibrate(pattern: LongArray) {
        val v = app.getSystemService(Vibrator::class.java) ?: return
        if (Build.VERSION.SDK_INT >= 26) v.vibrate(VibrationEffect.createWaveform(pattern, -1))
        else @Suppress("DEPRECATION") v.vibrate(pattern, -1)
    }
}
