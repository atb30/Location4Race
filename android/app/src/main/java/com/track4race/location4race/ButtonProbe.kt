package com.track4race.location4race

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.SystemClock
import android.view.KeyEvent
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Prueba de botones del reloj: anota qué botones llegan a la app y los
 * encendidos y apagados de pantalla (lo único que deja ver el botón de
 * encendido). Sirve para elegir el botón de alerta en cada modelo de reloj.
 */
class ButtonProbe(private val context: Context) {
    data class Entry(val time: String, val text: String, val highlight: Boolean = false)

    val entries = ArrayDeque<Entry>()
    var onChange: (() -> Unit)? = null
    /** Teclas que han llegado a la app (para el resumen). */
    val keysSeen = linkedSetOf<String>()
    var longPressSeen = false
        private set
    var multiPressSeen = false
        private set
    var screenToggles = 0
        private set

    private val toggles = ArrayDeque<Long>()
    private val clock = SimpleDateFormat("HH:mm:ss", Locale.getDefault())
    private var registered = false

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(ctx: Context, intent: Intent) {
            val off = intent.action == Intent.ACTION_SCREEN_OFF
            screenToggles++
            add(if (off) "Pantalla apagada (botón de encendido)" else "Pantalla encendida (botón de encendido)")
            val now = SystemClock.elapsedRealtime()
            toggles.addLast(now)
            while (toggles.isNotEmpty() && now - toggles.first() > 2000) toggles.removeFirst()
            if (toggles.size >= 3) {
                toggles.clear()
                multiPressSeen = true
                add("★ 3 pulsaciones rápidas del botón de encendido detectadas", highlight = true)
            }
        }
    }

    fun start() {
        if (registered) return
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_SCREEN_ON)
        }
        if (Build.VERSION.SDK_INT >= 33) context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        else context.registerReceiver(receiver, filter)
        registered = true
    }

    fun stop() {
        if (!registered) return
        runCatching { context.unregisterReceiver(receiver) }
        registered = false
        toggles.clear()
    }

    fun clear() {
        entries.clear(); keysSeen.clear(); longPressSeen = false; multiPressSeen = false; screenToggles = 0
        onChange?.invoke()
    }

    /** Una tecla que ha llegado a la app mientras la prueba está abierta. */
    fun key(event: KeyEvent) {
        val name = KeyEvent.keyCodeToString(event.keyCode).removePrefix("KEYCODE_")
        when {
            event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0 -> {
                keysSeen += name
                add("Botón «$name» (código ${event.keyCode}) pulsado")
            }
            event.action == KeyEvent.ACTION_DOWN && (event.isLongPress || event.repeatCount == 8) -> {
                longPressSeen = true
                add("★ Botón «$name» mantenido pulsado: sirve para la alerta", highlight = true)
            }
            event.action == KeyEvent.ACTION_UP -> {
                val held = event.eventTime - event.downTime
                add("Botón «$name» soltado (${held} ms)")
            }
        }
    }

    private fun add(text: String, highlight: Boolean = false) {
        entries.addFirst(Entry(clock.format(Date()), text, highlight))
        while (entries.size > 40) entries.removeLast()
        onChange?.invoke()
    }
}
