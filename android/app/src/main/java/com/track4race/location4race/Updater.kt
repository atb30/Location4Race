package com.track4race.location4race

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build
import android.os.Handler
import android.os.Looper
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

/**
 * Actualizaciones de la app del reloj desde la descarga pública de GitHub
 * (release «android-latest»: version.json + Location4Race.apk).
 *
 * - Si la app es la dueña del reloj (modo reloj del equipo), se instala sola,
 *   sin preguntar, y la app vuelve a abrirse.
 * - Si no, Android muestra su pantalla de «¿Instalar actualización?».
 * - Busca sola cada 6 h (nunca instala mientras se está en carrera) y a mano
 *   desde la pantalla escondida.
 */
class Updater(private val context: Context) {
    enum class State { IDLE, CHECKING, UP_TO_DATE, DOWNLOADING, INSTALLING, ERROR }

    @Volatile var state = State.IDLE; private set
    @Volatile var latest: Int = 0; private set
    @Volatile var detail: String = ""; private set
    var onChange: (() -> Unit)? = null

    val current: Int get() = BuildConfig.VERSION_CODE
    private val net = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var lastAutoCheck = 0L

    private fun set(s: State, d: String = "") { state = s; detail = d; main.post { onChange?.invoke() } }

    /** Búsqueda automática: como mucho cada 6 h y solo si no está grabando una carrera. */
    fun autoCheck(isTracking: Boolean) {
        val now = System.currentTimeMillis()
        if (isTracking || now - lastAutoCheck < 6 * 3600_000L) return
        lastAutoCheck = now
        checkAndInstall(auto = true)
    }

    fun checkAndInstall(auto: Boolean = false) {
        if (state == State.CHECKING || state == State.DOWNLOADING || state == State.INSTALLING) return
        set(State.CHECKING)
        net.execute {
            try {
                val info = JSONObject(fetchText("$BASE/version.json"))
                latest = info.optInt("versionCode", 0)
                if (latest <= current) { set(State.UP_TO_DATE, "Versión $current"); return@execute }
                // Sin el modo reloj del equipo, la búsqueda automática no interrumpe con la pantalla de instalar.
                if (auto && !Kiosk.isOwner(context)) { set(State.IDLE, "Hay una versión nueva (${latest})"); return@execute }
                set(State.DOWNLOADING)
                val apk = File(context.cacheDir, "update.apk")
                download("$BASE/Location4Race.apk", apk)
                set(State.INSTALLING)
                install(apk)
            } catch (e: Exception) {
                set(State.ERROR, e.message ?: "Sin conexión")
            }
        }
    }

    private fun open(url: String): HttpURLConnection {
        var target = URL(url)
        repeat(5) {
            val c = target.openConnection() as HttpURLConnection
            c.instanceFollowRedirects = false
            c.connectTimeout = 15000; c.readTimeout = 30000
            c.setRequestProperty("User-Agent", "Location4Race")
            val code = c.responseCode
            if (code in 300..399) {
                target = URL(target, c.getHeaderField("Location")); c.disconnect(); return@repeat
            }
            if (code != 200) { c.disconnect(); throw IllegalStateException("Error $code al descargar") }
            return c
        }
        throw IllegalStateException("Demasiadas redirecciones")
    }

    private fun fetchText(url: String): String = open(url).let { c -> c.inputStream.bufferedReader().use { it.readText() }.also { c.disconnect() } }

    private fun download(url: String, dest: File) {
        val c = open(url)
        c.inputStream.use { input -> dest.outputStream().use { input.copyTo(it) } }
        c.disconnect()
    }

    private fun install(apk: File) {
        val installer = context.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
            setAppPackageName(context.packageName)
            if (Build.VERSION.SDK_INT >= 31) setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
        }
        val id = installer.createSession(params)
        installer.openSession(id).use { session ->
            session.openWrite("base.apk", 0, apk.length()).use { out ->
                apk.inputStream().use { it.copyTo(out) }
                session.fsync(out)
            }
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
            val pi = PendingIntent.getBroadcast(context, id, Intent(context, UpdateResult::class.java), flags)
            session.commit(pi.intentSender)
        }
    }

    companion object {
        const val BASE = "https://github.com/atb30/Location4Race/releases/download/android-latest"
    }
}

/** Resultado de la instalación: si Android pide confirmación, abre su pantalla. */
class UpdateResult : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                @Suppress("DEPRECATION")
                val confirm = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT) ?: return
                confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(confirm)
            }
        }
    }
}

/** Tras actualizarse, vuelve a abrir la app (en el reloj del equipo es la pantalla de inicio). */
class UpdatedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        context.startActivity(Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}
