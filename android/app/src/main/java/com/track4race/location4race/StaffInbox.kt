package com.track4race.location4race

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.os.VibrationEffect
import android.os.Vibrator
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Mensajes entre la dirección del equipo (Track4Race) y el reloj de un miembro
 * del staff. Pregunta cada pocos segundos, avisa con vibración, sonido y
 * notificación, guarda la conversación para verla sin cobertura y manda lo
 * pendiente al recuperar la señal.
 */
class StaffInbox(private val context: Context, private val tracker: Tracker) {
    data class Message(
        val id: String, val fromStaff: Boolean, val author: String, val kind: String, val text: String,
        val duration: Double?, val createdAt: String, val delivered: Boolean, val read: Boolean,
    )
    data class Outgoing(val id: String, val kind: String, val text: String, val audioFile: String? = null, val duration: Double? = null, val error: String? = null)

    private val main = Handler(Looper.getMainLooper())
    private val net = Executors.newSingleThreadExecutor()
    private val prefs = context.getSharedPreferences("staff-inbox", Context.MODE_PRIVATE)
    private var lastSync = 0L
    private var inFlight = false
    private var synced = false
    private val pendingRead = mutableSetOf<String>()
    private var player: MediaPlayer? = null

    /** Qué es este dispositivo para Track4Race: decide qué pantallas ve. */
    enum class Access { UNKNOWN, PENDING, RIDER, STAFF }

    var access = Access.UNKNOWN; private set
    var memberName = ""; private set
    var role = ""; private set
    var quick: List<String> = emptyList(); private set
    var messages: List<Message> = emptyList(); private set
    var outgoing: List<Outgoing> = emptyList(); private set
    var online = true; private set
    /** Último mensaje de la dirección sin abrir, para el aviso en pantalla. */
    var banner: Message? = null
    /** La pantalla de mensajes está abierta: lo que llega se da por leído. */
    var viewing = false
    var playingId: String? = null; private set

    val unread get() = messages.count { !it.fromStaff && !it.read }

    init { load() }

    fun tick() {
        val now = SystemClock.elapsedRealtime()
        // Sin alta se pregunta a menudo para cambiar de pantalla en cuanto lo registran.
        val interval = if (access == Access.RIDER) 60_000 else 4_000
        if (inFlight || (lastSync != 0L && now - lastSync < interval)) return
        lastSync = now
        sync()
    }

    fun refreshNow() { lastSync = 0L; tick() }

    fun send(text: String, kind: String = "text") {
        val body = text.trim().take(500)
        if (body.isEmpty()) return
        outgoing = outgoing + Outgoing(UUID.randomUUID().toString(), kind, body)
        save()
        refreshNow()
    }

    /** Mensaje de voz grabado: se guarda en el dispositivo hasta poder enviarlo. */
    fun sendVoice(recording: java.io.File, duration: Double) {
        val dir = java.io.File(context.filesDir, "staff-voice").apply { mkdirs() }
        val id = UUID.randomUUID().toString()
        val target = java.io.File(dir, "$id.m4a")
        if (!recording.renameTo(target)) {
            runCatching { recording.copyTo(target, overwrite = true); recording.delete() }.onFailure { return }
        }
        outgoing = outgoing + Outgoing(id, "voice", "", target.name, duration)
        save()
        refreshNow()
    }

    /** Vuelve a intentar un mensaje que el servidor rechazó. */
    fun retry(id: String) {
        outgoing = outgoing.map { if (it.id == id) it.copy(error = null) else it }
        save()
        refreshNow()
    }

    fun discard(id: String) {
        outgoing.firstOrNull { it.id == id }?.audioFile?.let { java.io.File(java.io.File(context.filesDir, "staff-voice"), it).delete() }
        outgoing = outgoing.filter { it.id != id }
        save()
    }

    fun markAllRead() {
        val ids = messages.filter { !it.fromStaff && !it.read }.map { it.id }
        banner = null
        if (ids.isEmpty()) return
        messages = messages.map { if (it.id in ids) it.copy(read = true) else it }
        pendingRead += ids
        save()
        refreshNow()
    }

    fun togglePlay(message: Message) {
        if (playingId == message.id) { stopPlaying(); return }
        stopPlaying()
        val url = BuildConfig.API_BASE + "api/l4r/messages/audio/" + message.id + "?device=" + URLEncoder.encode(tracker.deviceId, "UTF-8")
        runCatching {
            player = MediaPlayer().apply {
                setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
                setDataSource(url)
                setOnPreparedListener { it.start() }
                setOnCompletionListener { stopPlaying() }
                setOnErrorListener { _, _, _ -> stopPlaying(); true }
                prepareAsync()
            }
            playingId = message.id
        }
    }

    fun stopPlaying() {
        runCatching { player?.release() }
        player = null
        playingId = null
    }

    // ---------------------------------------------------------------- Red

    private fun sync() {
        val device = tracker.deviceId
        if (device.isEmpty()) return
        inFlight = true
        val toSend = outgoing.filter { it.error == null }
        val undelivered = messages.filter { !it.fromStaff && !it.delivered }.map { it.id }
        val read = pendingRead.toList()
        val known = messages.map { it.id }.toSet()
        net.execute {
            val sent = mutableListOf<String>()
            val failed = mutableMapOf<String, String>()
            var reachable = true
            for (item in toSend) {
                val payload = JSONObject().put("device", device).put("kind", item.kind).put("text", item.text)
                val audio = item.audioFile?.let { java.io.File(java.io.File(context.filesDir, "staff-voice"), it) }
                if (audio != null) {
                    if (!audio.exists()) { failed[item.id] = "No se encuentra la grabación"; continue }
                    payload.put("audio_base64", android.util.Base64.encodeToString(audio.readBytes(), android.util.Base64.NO_WRAP))
                        .put("audio_mime", "audio/mp4").put("audio_duration", item.duration ?: 0.0)
                }
                val r = runCatching { post("api/l4r/messages/send", payload, if (audio != null) 30_000 else 8000) }.getOrNull()
                // Rechazado por el servidor: no se borra; queda a la vista con el motivo.
                if (r != null && (r.first == 400 || r.first == 403 || r.first == 413)) {
                    val reason = runCatching { JSONObject(r.second).optString("error") }.getOrNull()?.takeIf { it.isNotEmpty() }
                    failed[item.id] = reason ?: if (r.first == 413) "El servidor no admite audios tan grandes" else "El servidor lo ha rechazado (${r.first})"
                    continue
                }
                if (r == null || r.first !in 200..299) { reachable = r != null && r.first != 0; break }
                audio?.delete()
                sent += item.id
            }
            val result = if (reachable) runCatching {
                post("api/l4r/messages", JSONObject().put("device", device).put("delivered", JSONArray(undelivered)).put("read", JSONArray(read)))
            }.getOrNull() else null
            main.post {
                inFlight = false
                if (sent.isNotEmpty() || failed.isNotEmpty()) {
                    outgoing = outgoing.filter { it.id !in sent }.map { o -> failed[o.id]?.let { o.copy(error = it) } ?: o }
                    save()
                }
                if (result == null) { online = false; return@post }
                val (status, body) = result
                if (status == 404) { access = Access.PENDING; memberName = ""; online = true; messages = emptyList(); save(); return@post }
                if (status !in 200..299) { online = false; return@post }
                online = true
                pendingRead -= read.toSet()
                val json = runCatching { JSONObject(body) }.getOrNull() ?: return@post
                access = if (json.optBoolean("staff")) Access.STAFF else Access.RIDER
                memberName = json.optString("name")
                if (access != Access.STAFF) { messages = emptyList(); save(); return@post }
                role = json.optString("role")
                quick = json.optJSONArray("quick")?.let { a -> (0 until a.length()).map { a.getString(it) } } ?: emptyList()
                val list = json.optJSONArray("messages") ?: JSONArray()
                messages = (0 until list.length()).map { parse(list.getJSONObject(it)) }
                val fresh = messages.filter { it.id !in known && !it.fromStaff }
                if (viewing) markAllRead()
                if (fresh.isNotEmpty() && (synced || known.isNotEmpty())) announce(fresh.last(), fresh.size)
                synced = true
                save()
            }
        }
    }

    private fun parse(o: JSONObject) = Message(
        id = o.getString("id"),
        fromStaff = o.optString("from") == "staff",
        author = o.optString("author"),
        kind = o.optString("kind", "text"),
        text = o.optString("text"),
        duration = o.optJSONObject("audio")?.optDouble("duration")?.takeIf { !it.isNaN() },
        createdAt = o.optString("created_at"),
        delivered = !o.isNull("delivered_at") && o.has("delivered_at"),
        read = !o.isNull("read_at") && o.has("read_at"),
    )

    private fun post(path: String, payload: JSONObject, timeout: Int = 8000): Pair<Int, String> {
        val connection = URL(BuildConfig.API_BASE + path).openConnection() as HttpURLConnection
        return try {
            connection.requestMethod = "POST"
            connection.connectTimeout = 8000
            connection.readTimeout = timeout
            connection.doOutput = true
            connection.setRequestProperty("Content-Type", "application/json")
            connection.outputStream.use { it.write(payload.toString().toByteArray()) }
            val status = connection.responseCode
            val body = (if (status in 200..299) connection.inputStream else connection.errorStream)
                ?.bufferedReader()?.use { it.readText() } ?: ""
            status to body
        } finally {
            connection.disconnect()
        }
    }

    // ---------------------------------------------------------------- Avisos

    private fun announce(message: Message, count: Int) {
        if (!viewing) banner = message
        vibrate()
        val text = if (message.kind == "voice" && message.text.isEmpty()) "Mensaje de voz" else message.text
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        if (Build.VERSION.SDK_INT >= 26 && manager.getNotificationChannel(CHANNEL) == null) {
            manager.createNotificationChannel(NotificationChannel(CHANNEL, "Mensajes de la dirección", NotificationManager.IMPORTANCE_HIGH).apply {
                enableVibration(true)
                setSound(RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION), AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION).build())
            })
        }
        val open = PendingIntent.getActivity(context, 7, Intent(context, MainActivity::class.java).putExtra(MainActivity.EXTRA_MESSAGES, true)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(context, CHANNEL) else @Suppress("DEPRECATION") Notification.Builder(context)
        val notification = builder
            .setSmallIcon(android.R.drawable.sym_action_chat)
            .setContentTitle(message.author.ifEmpty { "Dirección del equipo" })
            .setContentText(if (count > 1) "$text (+${count - 1} más)" else text)
            .setStyle(Notification.BigTextStyle().bigText(text))
            .setAutoCancel(true)
            .setContentIntent(open)
            .setCategory(Notification.CATEGORY_MESSAGE)
            .build()
        runCatching { manager.notify(NOTIFICATION_ID, notification) }
    }

    private fun vibrate() {
        val vibrator = context.getSystemService(Vibrator::class.java) ?: return
        runCatching { vibrator.vibrate(VibrationEffect.createWaveform(longArrayOf(0, 350, 150, 350, 150, 600), -1)) }
    }

    fun clearNotification() {
        runCatching { context.getSystemService(NotificationManager::class.java)?.cancel(NOTIFICATION_ID) }
    }

    // ---------------------------------------------------------------- Guardado (sin cobertura)

    private fun save() {
        val m = JSONArray()
        messages.takeLast(300).forEach {
            m.put(JSONObject().put("id", it.id).put("from", if (it.fromStaff) "staff" else "director").put("author", it.author)
                .put("kind", it.kind).put("text", it.text).put("audio", JSONObject().put("duration", it.duration ?: JSONObject.NULL))
                .put("created_at", it.createdAt).put("delivered_at", if (it.delivered) "1" else JSONObject.NULL)
                .put("read_at", if (it.read) "1" else JSONObject.NULL))
        }
        val o = JSONArray()
        outgoing.forEach {
            o.put(JSONObject().put("id", it.id).put("kind", it.kind).put("text", it.text)
                .put("audio", it.audioFile ?: JSONObject.NULL).put("duration", it.duration ?: JSONObject.NULL)
                .put("error", it.error ?: JSONObject.NULL))
        }
        prefs.edit().putString("messages", m.toString()).putString("outgoing", o.toString())
            .putString("role", role).putString("quick", JSONArray(quick).toString())
            .putString("access", access.name).putString("name", memberName).apply()
    }

    private fun load() {
        runCatching {
            val m = JSONArray(prefs.getString("messages", "[]"))
            messages = (0 until m.length()).map { parse(m.getJSONObject(it)) }
            val o = JSONArray(prefs.getString("outgoing", "[]"))
            outgoing = (0 until o.length()).map { o.getJSONObject(it).let { j -> Outgoing(j.getString("id"), j.getString("kind"), j.getString("text"),
                j.optString("audio").takeIf { a -> a.isNotEmpty() && a != "null" }, j.optDouble("duration").takeIf { d -> !d.isNaN() },
                j.optString("error").takeIf { e -> e.isNotEmpty() && e != "null" }) } }
            role = prefs.getString("role", "") ?: ""
            val q = JSONArray(prefs.getString("quick", "[]"))
            quick = (0 until q.length()).map { q.getString(it) }
            access = runCatching { Access.valueOf(prefs.getString("access", "UNKNOWN")!!) }.getOrDefault(Access.UNKNOWN)
            memberName = prefs.getString("name", "") ?: ""
        }
    }

    companion object {
        private const val CHANNEL = "staff-messages"
        private const val NOTIFICATION_ID = 4242
    }
}
