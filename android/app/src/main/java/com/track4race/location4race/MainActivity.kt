package com.track4race.location4race

import android.Manifest
import android.annotation.SuppressLint
import android.os.SystemClock
import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.FrameLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast

/** Las tres pantallas de la skin nueva: inicio, emparejar y en carrera. */
class MainActivity : Activity() {
    /** Sensores que se pueden añadir desde el reloj: la cadencia la dan los potenciómetros. */
    private val editableKinds = listOf(Kind.HEART, Kind.POWER)

    private enum class Kind(val key: String, val title: String, val addTitle: String, val unit: String, val wakeUp: String) {
        HEART("heart", "Pulso", "Añadir pulso", "lpm", "Ponte la banda y humedece los electrodos"),
        POWER("power", "Potencia", "Añadir potencia", "W", "Pedalea o gira las bielas unas vueltas"),
        CADENCE("cadence", "Cadencia", "Añadir cadencia", "rpm", "Gira las bielas unas vueltas"),
    }

    private sealed class Screen {
        object Home : Screen()
        data class Pair(val kind: Kind) : Screen()
        object Race : Screen()
        object Messages : Screen()
        object ButtonTest : Screen()
        object Alert : Screen()
    }

    private val app get() = application as L4RApp
    private val main = Handler(Looper.getMainLooper())
    private var screen: Screen = Screen.Home
    private var signature = ""
    private val liveValues = mutableMapOf<String, TextView>()
    private lateinit var scroll: ScrollView
    private var copiedUntil = 0L
    private val voice by lazy { VoiceRecorder(this) }

    private val refresher = object : Runnable {
        override fun run() {
            render()
            main.postDelayed(this, 1000)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        scroll = ScrollView(this).apply { setBackgroundColor(GROUND); isFillViewport = true }
        // Pantalla de inicio con el logo de Mirat y la corredora del reloj, 2,5 s al abrir la app.
        if (savedInstanceState == null) {
            setContentView(splashView())
            main.postDelayed({ setContentView(scroll); signature = ""; render() }, 2500)
        } else setContentView(scroll)
        if (intent?.getBooleanExtra(EXTRA_MESSAGES, false) == true) screen = Screen.Messages
        if (intent?.getBooleanExtra(EXTRA_ALERT, false) == true) openAlert()
        if (intent?.getBooleanExtra(EXTRA_POWER, false) == true) main.postDelayed({ powerOff() }, 300)
        // La alerta enciende la pantalla aunque el reloj esté bloqueado.
        if (Build.VERSION.SDK_INT >= 27) { setShowWhenLocked(true); setTurnScreenOn(true) }
        app.alert.onChange = { main.post { signature = ""; render() } }
        app.alert.onPowerMenu = { releaseForPowerOff() }
    }

    private fun openAlert() {
        screen = Screen.Alert
        signature = ""
        window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    /** Botón rojo: se mantiene pulsado 3 s (con cuenta atrás y vibración) para enviar la alerta. */
    @SuppressLint("ClickableViewAccessibility")
    private fun alertHoldButton(): View {
        val idle = "⚠  ALERTA\nmantén pulsado 3 s"
        val button = text(idle, 18f, Color.WHITE, bold = true).apply {
            gravity = Gravity.CENTER; background = rounded(RED, 24); minHeight = dp(84)
        }
        var downAt = 0L
        val tick = object : Runnable {
            override fun run() {
                if (downAt == 0L) return
                val held = SystemClock.elapsedRealtime() - downAt
                if (held >= 3000) {
                    downAt = 0L
                    button.text = idle
                    app.alert.sendNow()
                    show(Screen.Alert)
                    return
                }
                button.text = "⚠  ALERTA\nsuelta para cancelar · ${3 - held / 1000}"
                button.performHapticFeedback(android.view.HapticFeedbackConstants.KEYBOARD_TAP)
                main.postDelayed(this, 250)
            }
        }
        button.setOnTouchListener { v, e ->
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> { downAt = SystemClock.elapsedRealtime(); v.alpha = 0.8f; main.post(tick) }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> { downAt = 0L; v.alpha = 1f; button.text = idle; main.removeCallbacks(tick) }
            }
            true
        }
        return button
    }

    /** Botón «Apagar el reloj» al final de las pantallas de inicio (no en carrera). */
    private fun addPowerButton(root: LinearLayout) {
        root.addView(text("⏻  Apagar el reloj", 14f, INK, bold = true).apply {
            gravity = Gravity.CENTER; background = rounded(Color.WHITE, 12, stroke = LINE); minHeight = dp(44)
            setOnClickListener { powerOff() }
        }, margins(top = 18))
    }

    /** Abre el menú de apagar de Android (con el servicio de accesibilidad de la app). */
    fun powerOff() {
        powerOffUntil = System.currentTimeMillis() + 60_000
        runCatching { stopLockTask() }
        if (PowerMenuService.open()) return
        // Sin el permiso de accesibilidad: la app queda suelta 1 minuto y se pide
        // mantener pulsado el botón lateral, que ya abre el menú de apagar normal.
        val root = column(padding = 16).apply { gravity = Gravity.CENTER; setBackgroundColor(NAVY) }
        root.addView(text("⏻", 44f, Color.WHITE, bold = true).apply { gravity = Gravity.CENTER })
        root.addView(text("Mantén pulsado ahora el botón lateral para apagar", 18f, Color.WHITE, bold = true).apply { gravity = Gravity.CENTER }, margins(top = 8))
        root.addView(text("Tienes 1 minuto. Después la app se vuelve a fijar sola.", 13f, 0xCCFFFFFF.toInt()).apply { gravity = Gravity.CENTER }, margins(top = 6))
        root.addView(text("Cancelar", 15f, NAVY, bold = true).apply {
            gravity = Gravity.CENTER; background = rounded(Color.WHITE, 14); minHeight = dp(48)
            setOnClickListener { powerOffUntil = 0L; Kiosk.apply(this@MainActivity); signature = ""; render() }
        }, margins(top = 16))
        signature = "power-off"
        scroll.removeAllViews()
        scroll.addView(root)
        main.postDelayed({ if (signature == "power-off") { signature = ""; render() } }, 60_000)
    }

    /** Botón lateral mantenido: se suelta la app fijada para que Android muestre su menú de apagar. */
    private var powerOffUntil = 0L
    private fun releaseForPowerOff() {
        if (!Kiosk.isPinned(this) && !Kiosk.isActive(this)) return
        powerOffUntil = System.currentTimeMillis() + 60_000
        runCatching { stopLockTask() }
        android.widget.Toast.makeText(this, "Vuelve a mantener pulsado el botón para apagar", android.widget.Toast.LENGTH_LONG).show()
    }

    /** Pantalla roja de la alerta: cuenta atrás con Cancelar, luego estado del envío. */
    private fun renderAlert() {
        val a = app.alert
        val left = ((a.countdownEndsAt - System.currentTimeMillis()) / 1000).coerceAtLeast(0)
        val sig = "alert|${a.state}|$left"
        if (sig == signature) return
        signature = sig
        val root = column(padding = 16).apply { gravity = Gravity.CENTER; setBackgroundColor(if (a.state == RiderAlert.State.SEEN) GREEN else RED) }
        val title = when (a.state) {
            RiderAlert.State.COUNTDOWN -> "ALERTA en $left s"
            RiderAlert.State.SENDING -> "Enviando alerta…"
            RiderAlert.State.SENT -> "Alerta enviada"
            RiderAlert.State.SEEN -> "El equipo la ha visto"
            RiderAlert.State.IDLE -> "Alerta cancelada"
        }
        root.addView(text(title, 24f, Color.WHITE, bold = true).apply { gravity = Gravity.CENTER }, margins(top = 8))
        val sub = when (a.state) {
            RiderAlert.State.COUNTDOWN -> "Se avisará al equipo con tu posición"
            RiderAlert.State.SENDING -> "Sin cobertura se reintenta sola"
            RiderAlert.State.SENT -> "Espera, el coche está avisado"
            RiderAlert.State.SEEN -> "Vienen hacia ti"
            RiderAlert.State.IDLE -> ""
        }
        if (sub.isNotEmpty()) root.addView(text(sub, 14f, Color.WHITE).apply { gravity = Gravity.CENTER }, margins(top = 6))
        val button = when (a.state) {
            RiderAlert.State.COUNTDOWN -> "Cancelar" to { a.cancel(); show(Screen.Home) }
            RiderAlert.State.SENT, RiderAlert.State.SEEN -> "Cerrar" to { a.dismiss(); show(if (app.tracker.isTracking) Screen.Race else Screen.Home) }
            else -> null
        }
        if (button != null) root.addView(text(button.first, 18f, if (a.state == RiderAlert.State.SEEN) GREEN else RED, bold = true).apply {
            gravity = Gravity.CENTER; background = rounded(Color.WHITE, 16); minHeight = dp(56)
            setOnClickListener { button.second() }
        }, margins(top = 18))
        scroll.removeAllViews()
        scroll.addView(root)
    }

    /** Arranque: logo de Mirat Salamanca y el nombre de la corredora asignada a este reloj. */
    private fun splashView(): View = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        gravity = Gravity.CENTER
        setBackgroundColor(Color.BLACK) // pantalla AMOLED: negro gasta menos batería
        setPadding(dp(18), dp(18), dp(18), dp(18))
        addView(android.widget.ImageView(this@MainActivity).apply {
            setImageResource(R.drawable.mirat_logo)
            adjustViewBounds = true
            scaleType = android.widget.ImageView.ScaleType.FIT_CENTER
        }, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f))
        val name = app.inbox.memberName.trim()
        addView(TextView(this@MainActivity).apply {
            text = if (name.isNotEmpty()) name else "Location4Race"
            setTextColor(Color.WHITE)
            textSize = if (name.isNotEmpty()) 20f else 14f
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            maxLines = 2
        }, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(10) })
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.getBooleanExtra(EXTRA_MESSAGES, false)) show(Screen.Messages)
        if (intent.getBooleanExtra(EXTRA_ALERT, false)) { openAlert(); render() }
        if (intent.getBooleanExtra(EXTRA_POWER, false)) powerOff()
    }

    override fun onResume() {
        super.onResume()
        // Modo reloj del equipo, si está activado (salvo el minuto para apagar con el botón).
        if (System.currentTimeMillis() > powerOffUntil) Kiosk.apply(this)
        updater.onChange = { signature = ""; render() }
        updater.autoCheck(app.tracker.isTracking)
        // GPS encendido desde que se abre la app, para que al empezar ya tenga satélites.
        gps.start()
        main.post(refresher)
    }

    override fun onPause() {
        if (voice.isRecording) { voice.cancel(); talkButtons.clear() }
        main.removeCallbacks(refresher)
        if (screen is Screen.Pair) app.sensors.stopScan()
        gps.stop() // con la pantalla apagada, el GPS solo lo usa el seguimiento
        super.onPause()
    }

    @Deprecated("Navegación hacia atrás")
    override fun onBackPressed() {
        if (screen is Screen.Pair || screen is Screen.Messages) show(if (app.tracker.isTracking) Screen.Race else Screen.Home)
        else @Suppress("DEPRECATION") super.onBackPressed()
    }

    private fun show(next: Screen) {
        if (screen is Screen.Pair && next !is Screen.Pair) app.sensors.stopScan()
        if (screen is Screen.Messages && next !is Screen.Messages) { app.inbox.viewing = false; app.inbox.stopPlaying() }
        if (next is Screen.Messages) { app.inbox.viewing = true; app.inbox.markAllRead(); app.inbox.clearNotification() }
        if (screen is Screen.ButtonTest && next !is Screen.ButtonTest) { probe.stop(); probe.onChange = null; gps.onChange = null }
        app.alert.suppressed = next is Screen.ButtonTest
        // En la pantalla escondida la pantalla no se apaga (para ver cómo coge satélites).
        if (next is Screen.ButtonTest) window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        else if (screen is Screen.ButtonTest) window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        if (next is Screen.ButtonTest) { gps.start(); gps.onChange = { main.post { signature = ""; render() } } }
        if (next is Screen.ButtonTest) { probe.start(); probe.onChange = { main.post { signature = ""; render() } } }
        screen = next
        signature = ""
        scroll.scrollTo(0, 0)
        render()
    }

    private fun render() {
        if (signature == "power-off" && System.currentTimeMillis() < powerOffUntil) return
        // Mientras se graba no se redibuja la pantalla (se perdería el dedo sobre el botón).
        if (voice.isRecording) { updateRecording(); return }
        if (screen is Screen.Messages && !app.inbox.viewing) { app.inbox.viewing = true; app.inbox.markAllRead() }
        if (screen is Screen.Alert && app.alert.state == RiderAlert.State.IDLE) screen = Screen.Home
        if (screen !is Screen.Messages && screen !is Screen.ButtonTest && screen !is Screen.Alert) {
            if (app.tracker.isTracking && screen !is Screen.Race) screen = Screen.Race
            if (!app.tracker.isTracking && screen is Screen.Race) screen = Screen.Home
        }
        val access = app.inbox.access
        val staff = access == StaffInbox.Access.STAFF
        val pending = access == StaffInbox.Access.PENDING || access == StaffInbox.Access.UNKNOWN
        when (val s = screen) {
            Screen.Messages -> renderMessages()
            Screen.ButtonTest -> renderButtonTest()
            Screen.Alert -> renderAlert()
            Screen.Home -> when {
                staff -> renderStaffHome()
                pending -> renderPending()
                else -> renderHome()
            }
            is Screen.Pair -> renderPair(s.kind)
            Screen.Race -> if (staff) renderStaffRace() else renderRace()
        }
    }

    // ---------------------------------------------------------------- Inicio

    private data class Slot(val name: String?, val connected: Boolean, val viaPower: Boolean)

    private fun slot(kind: Kind): Slot {
        val sensors = app.sensors
        val mine = sensors.selected.filter { kind.key in sensors.kinds(it) }
        val pick = mine.sortedWith(
            compareByDescending<String> { it in sensors.connected }
                .thenBy { if (kind == Kind.CADENCE && "power" in sensors.kinds(it)) 1 else 0 },
        ).firstOrNull()
        if (pick == null) return Slot(null, false, false)
        return Slot(sensors.names[pick] ?: "Sensor Bluetooth", pick in sensors.connected, kind == Kind.CADENCE && "power" in sensors.kinds(pick))
    }

    private fun checks(): List<Pair<String, Boolean?>> {
        val tracker = app.tracker
        val sensors = app.sensors
        val gps: Boolean? = if (!tracker.hasLocationPermission()) null else tracker.isGpsEnabled
        val bt: Boolean? = when (sensors.bluetoothState) {
            "poweredOn" -> true
            "poweredOff", "unsupported" -> false
            else -> null
        }
        val covered = editableKinds.count { slot(it).connected }
        return listOf(
            (if (app.remote.isAuthorized == false) "Sin autorizar" else "Autorizado") to app.remote.isAuthorized,
            "GPS" to gps,
            "Bluetooth" to bt,
            "Sensores $covered/${editableKinds.size}" to (if (covered > 0) true else null),
        )
    }

    private fun renderHome() {
        val slots = editableKinds.map { slot(it) }
        val list = checks()
        val sig = "home|${staffSignature()}|$slots|$list|${app.tracker.message}|${app.tracker.pendingCount}|${System.currentTimeMillis() < copiedUntil}"
        if (sig == signature) { updateLive(); return }
        signature = sig
        liveValues.clear()
        val y = scroll.scrollY
        val root = column(padding = 14)

        // Cabecera e identificador
        val header = row().apply { gravity = Gravity.CENTER_VERTICAL }
        header.addView(text("Location4Race", 18f, INK, bold = true).also { secretEntry(it) }, LinearLayout.LayoutParams(0, wrap(), 1f))
        val id = app.tracker.deviceId
        val chip = text(if (System.currentTimeMillis() < copiedUntil) "Copiado" else id.take(8) + "…" + id.takeLast(4), 12f, NAVY, bold = true).apply {
            typeface = Typeface.MONOSPACE
            background = rounded(Color.WHITE, 99, stroke = LINE)
            setPadding(dp(10), dp(6), dp(10), dp(6))
            setOnClickListener {
                (getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("ID", id))
                copiedUntil = System.currentTimeMillis() + 1500
                render()
            }
        }
        header.addView(chip)
        root.addView(header)
        addStaffEntry(root)

        // Lista de comprobación
        val done = list.count { it.second == true }
        val card = column(padding = 14).apply { background = rounded(NAVY, 18) }
        card.addView(text(if (done == list.size) "Listo para salir" else "Casi listo para salir", 18f, Color.WHITE, bold = true))
        // La lista a un lado y el botón de iniciar en el hueco libre, dentro del mismo recuadro.
        val inner = row()
        val checksCol = column()
        list.forEach { (label, state) ->
            val mark = when (state) { true -> "✓"; false -> "!"; null -> "○" }
            checksCol.addView(text("$mark  $label", 14f, Color.WHITE).apply { setPadding(0, dp(4), 0, 0); maxLines = 1 })
        }
        inner.addView(checksCol, LinearLayout.LayoutParams(wrap(), wrap()))
        val enabled = app.tracker.deviceId.isNotEmpty()
        val start = text("▶\nIniciar\nseguimiento", 14f, NAVY, bold = true).apply {
            gravity = Gravity.CENTER
            background = rounded(Color.WHITE, 14)
            setPadding(dp(4), dp(4), dp(4), dp(4))
            alpha = if (enabled) 1f else 0.5f
            setOnClickListener { startPressed() }
        }
        inner.addView(start, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1f).apply { leftMargin = dp(12); topMargin = dp(4) })
        card.addView(inner)
        if (app.remote.isAuthorized == false) {
            card.addView(text("Entrega el identificador al administrador para que lo autorice en Track4Race.", 12f, Color.WHITE).apply { setPadding(0, dp(6), 0, 0) })
        }
        if (!app.tracker.isGpsEnabled && app.tracker.hasLocationPermission()) {
            card.setOnClickListener { startActivity(Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS)) }
        }
        root.addView(card, margins(top = 12))

        root.addView(text("Mis sensores", 16f, INK, bold = true), margins(top = 14))
        editableKinds.forEachIndexed { i, kind -> root.addView(slotView(kind, slots[i]), margins(top = 8)) }

        // Iniciar: ahora va dentro del recuadro azul de arriba.
        val status = if (app.tracker.pendingCount > 0) "${app.tracker.message} · ${app.tracker.pendingCount} por enviar"
            else if (app.tracker.message.startsWith("Listo") || app.tracker.message.startsWith("Seguimiento detenido")) "Posición cada 2 s · sigue con la pantalla apagada"
            else app.tracker.message
        root.addView(text(status, 12f, MUTED).apply { gravity = Gravity.CENTER }, margins(top = 6))

        addPowerButton(root)
        scroll.removeAllViews()
        scroll.addView(root)
        scroll.post { scroll.scrollTo(0, y) }
        updateLive()
    }

    private fun slotView(kind: Kind, slot: Slot): View {
        val r = row().apply {
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(12), dp(10), dp(12), dp(10))
            background = if (slot.name == null) rounded(0xFFF8FAFD.toInt(), 16, stroke = 0xFF9FB0CC.toInt(), dashed = true)
                else rounded(Color.WHITE, 16, stroke = LINE)
            // Añadir o quitar sensores en el reloj pide el código del equipo (desde Track4Race no).
            setOnClickListener { askKioskPin { openPair(kind) } }
        }
        val texts = column()
        texts.addView(text(if (slot.name == null) "+  ${kind.addTitle}" else kind.title, 15f, if (slot.name == null) NAVY else INK, bold = true))
        val subtitle = when {
            slot.name == null && kind == Kind.HEART && app.sensors.hasWatchHeartRate -> "Sin banda: se usará el pulso del reloj"
            slot.name == null && kind == Kind.CADENCE -> "Opcional · muchos potenciómetros ya la dan"
            slot.name == null -> "Toca para buscar"
            slot.viaPower -> "Desde ${slot.name}"
            slot.connected -> "${slot.name} · Conectado"
            else -> "${slot.name} · Esperando conexión"
        }
        texts.addView(text(subtitle, 12f, if (slot.name != null && !slot.connected) AMBER else MUTED))
        r.addView(texts, LinearLayout.LayoutParams(0, wrap(), 1f))
        if (slot.name != null || (kind == Kind.HEART && app.sensors.hasWatchHeartRate)) {
            val value = text("—", 22f, INK, bold = true)
            liveValues[kind.key] = value
            r.addView(value)
            r.addView(text(" ${kind.unit}", 11f, MUTED))
        }
        return r
    }

    private fun updateLive() {
        val t = app.sensors.telemetry()
        liveValues["heart"]?.text = t.heartRate?.toString() ?: "—"
        liveValues["power"]?.text = t.power?.toString() ?: "—"
        liveValues["cadence"]?.text = t.cadence?.toString() ?: "—"
    }

    private fun startPressed() {
        val needed = mutableListOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION, Manifest.permission.BODY_SENSORS)
        if (Build.VERSION.SDK_INT >= 31) needed += listOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
        if (Build.VERSION.SDK_INT >= 33) needed += Manifest.permission.POST_NOTIFICATIONS
        val missing = needed.filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
        if (missing.isNotEmpty()) requestPermissions(missing.toTypedArray(), REQUEST_START) else beginTracking()
    }

    @SuppressLint("BatteryLife")
    private fun beginTracking() {
        if (!app.tracker.hasLocationPermission()) {
            Toast.makeText(this, "Sin permiso de ubicación no se puede enviar la posición", Toast.LENGTH_LONG).show()
            return
        }
        // Que el ahorro de batería no cierre la app en mitad de la salida.
        val power = getSystemService(POWER_SERVICE) as PowerManager
        if (!power.isIgnoringBatteryOptimizations(packageName)) {
            runCatching {
                startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")))
            }
        }
        app.startTracking()
        main.postDelayed({ render() }, 500)
    }

    // ---------------------------------------------------------------- Emparejar

    private fun openPair(kind: Kind) {
        val needed = if (Build.VERSION.SDK_INT >= 31) listOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
            else listOf(Manifest.permission.ACCESS_FINE_LOCATION)
        val missing = needed.filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
        show(Screen.Pair(kind))
        if (missing.isNotEmpty()) requestPermissions(missing.toTypedArray(), REQUEST_SCAN) else app.sensors.startScan(120_000)
    }

    private data class Candidate(val address: String, val name: String, val rssi: Int?, val mine: Boolean, val connected: Boolean, val note: String)

    private fun candidates(kind: Kind): List<Candidate> {
        val s = app.sensors
        fun fits(a: String) = kind.key in s.kinds(a) || (kind == Kind.CADENCE && "power" in s.kinds(a))
        fun note(a: String, mine: Boolean, connected: Boolean): String = when {
            mine && connected -> "Vinculado y conectado"
            mine -> "Vinculado · esperando conexión"
            kind == Kind.CADENCE && "power" in s.kinds(a) -> "Potenciómetro · suele dar cadencia"
            else -> "Libre"
        }
        val now = System.currentTimeMillis()
        val mine = s.selected.filter(::fits).map { Candidate(it, s.names[it] ?: "Sensor Bluetooth", s.discovered[it]?.rssi, true, it in s.connected, note(it, true, it in s.connected)) }
        val nearby = s.discovered.filter { it.key !in s.selected && now - it.value.seenAt < 60_000 && fits(it.key) }
            .entries.sortedByDescending { it.value.rssi }
            .map { Candidate(it.key, s.names[it.key] ?: it.value.name, it.value.rssi, false, false, note(it.key, false, false)) }
        return mine.sortedBy { it.name } + nearby
    }

    private fun renderPair(kind: Kind) {
        val list = candidates(kind)
        val sig = "pair|$kind|${list.map { "${it.address}${it.mine}${it.connected}${(it.rssi ?: 0) / 10}" }}|${app.sensors.isScanning}|${app.sensors.bluetoothState}"
        if (sig == signature) return
        signature = sig
        val y = scroll.scrollY
        val root = column(padding = 14)
        root.addView(text("‹ Mis sensores", 15f, NAVY, bold = true).apply {
            minHeight = dp(40); gravity = Gravity.CENTER_VERTICAL
            setOnClickListener { show(Screen.Home) }
        })
        root.addView(text(kind.addTitle, 22f, INK, bold = true))
        root.addView(text("Solo sensores de ${kind.title.lowercase()}, del más cercano al más lejano.", 13f, MUTED), margins(top = 2))
        val tip = column(padding = 12).apply { background = rounded(Color.WHITE, 16, stroke = LINE) }
        tip.addView(text(kind.wakeUp, 14f, INK, bold = true))
        tip.addView(text(if (app.sensors.isScanning) "Así se despierta y aparece aquí. Buscando…" else app.sensors.status, 12f, MUTED))
        root.addView(tip, margins(top = 10))
        if (app.sensors.bluetoothState != "poweredOn") {
            root.addView(text(app.sensors.status, 13f, AMBER), margins(top = 8))
        }
        root.addView(text("CERCA DE TI", 12f, MUTED, bold = true), margins(top = 12))
        if (list.isEmpty()) root.addView(text("Todavía no aparece ninguno. Espera unos segundos.", 13f, MUTED), margins(top = 6))
        list.forEach { root.addView(candidateView(it), margins(top = 8)) }
        if (!app.sensors.isScanning) {
            root.addView(text("Buscar otra vez", 14f, NAVY, bold = true).apply {
                gravity = Gravity.CENTER; minHeight = dp(44); background = rounded(NAVY_SOFT, 12)
                setOnClickListener { app.sensors.startScan(120_000); render() }
            }, margins(top = 10))
        }
        val hasOne = list.any { it.mine }
        root.addView(text(if (hasOne) "Hecho" else "Ahora no", 16f, if (hasOne) Color.WHITE else NAVY, bold = true).apply {
            gravity = Gravity.CENTER; minHeight = dp(52)
            background = if (hasOne) rounded(NAVY, 16) else rounded(Color.WHITE, 16, stroke = LINE)
            setOnClickListener { show(Screen.Home) }
        }, margins(top = 14))
        scroll.removeAllViews()
        scroll.addView(root)
        scroll.post { scroll.scrollTo(0, y) }
    }

    private fun candidateView(c: Candidate): View {
        val r = row().apply {
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(12), dp(10), dp(10), dp(10))
            background = rounded(Color.WHITE, 16, stroke = if (c.mine && c.connected) GREEN else LINE)
        }
        val texts = column()
        val bars = c.rssi?.let { if (it > -60) "▮▮▮▮" else if (it > -70) "▮▮▮▯" else if (it > -80) "▮▮▯▯" else "▮▯▯▯" } ?: ""
        texts.addView(text(c.name, 15f, INK, bold = true))
        texts.addView(text(listOf(bars, c.note).filter { it.isNotEmpty() }.joinToString("  "), 12f, if (c.mine && !c.connected) AMBER else MUTED))
        r.addView(texts, LinearLayout.LayoutParams(0, wrap(), 1f))
        if (c.mine) {
            r.addView(text("Quitar", 13f, RED, bold = true).apply {
                setPadding(dp(10), dp(8), dp(10), dp(8)); background = rounded(RED_SOFT, 10)
                setOnClickListener { app.sensors.forget(c.address); render() }
            })
        } else {
            r.addView(text("Vincular", 14f, Color.WHITE, bold = true).apply {
                setPadding(dp(14), dp(10), dp(14), dp(10)); background = rounded(NAVY, 12)
                setOnClickListener { app.sensors.connect(c.address); render() }
            })
        }
        return r
    }

    // ---------------------------------------------------------------- En carrera

    private var raceBuilt = false
    private lateinit var raceClock: TextView
    private lateinit var raceStaff: LinearLayout
    private var raceStaffSig = ""
    private lateinit var racePower: TextView
    private lateinit var raceHeart: TextView
    private lateinit var raceCadence: TextView
    private lateinit var raceSent: TextView
    private lateinit var raceQueue: TextView
    private lateinit var raceSensors: TextView

    private fun renderRace() {
        if (signature != "race") {
            signature = "race"
            buildRace()
        }
        val staffSig = staffSignature()
        if (staffSig != raceStaffSig) { raceStaffSig = staffSig; raceStaff.removeAllViews(); addStaffEntry(raceStaff) }
        val now = System.currentTimeMillis()
        val start = app.tracker.session * 1000
        val s = if (start > 0) maxOf(0L, (now - start) / 1000) else 0L
        raceClock.text = String.format("%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
        val t = app.sensors.telemetry()
        racePower.text = t.power?.toString() ?: "—"
        raceHeart.text = t.heartRate?.toString() ?: "—"
        raceCadence.text = t.cadence?.toString() ?: "—"
        val last = app.tracker.lastReportAt
        raceSent.text = if (last == null) "Buscando GPS…" else {
            val ago = (now - last) / 1000
            if (ago < 60) "hace $ago s" else "hace ${ago / 60} min"
        }
        raceSent.setTextColor(if (last != null && now - last <= 15_000) GREEN else AMBER)
        val pending = app.tracker.pendingCount
        raceQueue.text = if (pending > 1) "$pending en cola" else "Al día"
        raceQueue.setTextColor(if (pending > 1) AMBER else GREEN)
        val total = app.sensors.selected.size
        val ok = app.sensors.selected.count { it in app.sensors.connected }
        raceSensors.text = if (total == 0) "Sin sensores" else "$ok de $total OK"
        raceSensors.setTextColor(if (total == 0) MUTED else if (ok == total) GREEN else AMBER)
    }

    private fun buildRace() {
        val root = column(padding = 14)
        val top = row().apply { gravity = Gravity.CENTER_VERTICAL }
        top.addView(text("● EN DIRECTO", 13f, GREEN, bold = true).apply {
            background = rounded(GREEN_SOFT, 99); setPadding(dp(10), dp(5), dp(10), dp(5))
        })
        top.addView(View(this), LinearLayout.LayoutParams(0, 1, 1f))
        raceClock = text("0:00:00", 20f, INK, bold = true)
        top.addView(raceClock)
        root.addView(top)
        // Potencia, pulso y cadencia en una sola fila (compacta).
        val tiles = row()
        fun tile(label: String, labelColor: Int, bg: Int, valueColor: Int, weight: Float, size: Float): TextView {
            val c = column(padding = 6).apply {
                gravity = Gravity.CENTER_HORIZONTAL
                background = if (bg == Color.WHITE) rounded(bg, 12, stroke = LINE) else rounded(bg, 12)
            }
            c.addView(text(label, 10f, labelColor, bold = true).apply { gravity = Gravity.CENTER })
            val v = text("—", size, valueColor, bold = true).apply { gravity = Gravity.CENTER; maxLines = 1 }
            c.addView(v)
            tiles.addView(c, LinearLayout.LayoutParams(0, wrap(), weight).apply { if (tiles.childCount > 0) leftMargin = dp(5) })
            return v
        }
        racePower = tile("W", 0xFFC9D6EC.toInt(), NAVY, Color.WHITE, 1.25f, 26f)
        raceHeart = tile("lpm", RED, Color.WHITE, INK, 1f, 22f)
        raceCadence = tile("rpm", NAVY, Color.WHITE, INK, 1f, 22f)
        root.addView(tiles, margins(top = 8))

        // Botón rojo de ALERTA: mantenerlo pulsado 3 s avisa al equipo en Track for Race.
        root.addView(alertHoldButton(), margins(top = 8))

        val status = column(padding = 12).apply { background = rounded(Color.WHITE, 16, stroke = LINE) }
        fun statusRow(label: String): TextView {
            val r = row()
            r.addView(text(label, 13f, INK), LinearLayout.LayoutParams(0, wrap(), 1f))
            val v = text("", 13f, GREEN, bold = true)
            r.addView(v)
            status.addView(r, margins(top = if (status.childCount > 0) 6 else 0))
            return v
        }
        raceSent = statusRow("Posición enviada")
        raceQueue = statusRow("Cobertura")
        raceSensors = statusRow("Sensores")
        root.addView(status, margins(top = 8))

        // Mensajes del staff debajo; para detener hay que bajar (así no se pulsa sin querer).
        raceStaff = column()
        root.addView(raceStaff, margins(top = 8))
        raceStaffSig = ""

        root.addView(text("Tu equipo te ve en Track4Race. No hace falta tocar nada.", 12f, NAVY).apply {
            background = rounded(NAVY_SOFT, 12); setPadding(dp(10), dp(8), dp(10), dp(8))
        }, margins(top = 8))

        root.addView(HoldToStop(this) { app.stopTracking(); show(Screen.Home) }, LinearLayout.LayoutParams(match(), dp(56)).apply { topMargin = dp(48) })
        scroll.removeAllViews()
        scroll.addView(root)
    }

    // ---------------------------------------------------------------- Prueba de botones (pantalla escondida)

    private val probe by lazy { ButtonProbe(applicationContext) }
    private val updater by lazy { Updater(applicationContext) }
    private val gps by lazy { GpsProbe(applicationContext) }

    /** Mantener pulsado 3 s el título abre la prueba de botones. */
    @SuppressLint("ClickableViewAccessibility")
    private fun secretEntry(view: View) {
        var downAt = 0L
        view.setOnTouchListener { v, e ->
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downAt = SystemClock.elapsedRealtime()
                    v.postDelayed({
                        if (downAt != 0L && SystemClock.elapsedRealtime() - downAt >= 2900) {
                            v.performHapticFeedback(android.view.HapticFeedbackConstants.LONG_PRESS)
                            show(Screen.ButtonTest)
                        }
                    }, 3000)
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> downAt = 0L
            }
            true
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (screen is Screen.ButtonTest) {
            probe.key(event)
            return true // en la prueba ningún botón hace su función normal
        }
        return super.dispatchKeyEvent(event)
    }

    private fun renderButtonTest() {
        val sig = "buttons|${probe.entries.size}|${probe.entries.firstOrNull()}|${updater.state}|${updater.detail}|${Kiosk.isPinned(this)}|${Kiosk.isActive(this)}|${gps.used}|${gps.inView}|${gps.last?.time}"
        if (sig == signature) return
        signature = sig
        val root = column(padding = 12)
        val header = row().apply { gravity = Gravity.CENTER_VERTICAL }
        header.addView(text("‹ Volver", 14f, NAVY, bold = true).apply {
            setPadding(0, dp(6), dp(12), dp(6))
            setOnClickListener { show(Screen.Home) }
        })
        header.addView(text("Prueba de botones", 17f, INK, bold = true), LinearLayout.LayoutParams(0, wrap(), 1f))
        root.addView(header)
        root.addView(text("1. Pulsa el botón pequeño de la derecha: una vez y luego mantenido 2 s.\n2. Pulsa la corona.\n3. Pulsa 3 veces rápido el botón de encendido.", 13f, MUTED), margins(top = 6))

        // Resumen: qué sirve para la alerta en este reloj.
        val summary = column(padding = 10).apply { background = rounded(Color.WHITE, 14, stroke = LINE) }
        summary.addView(text("Botones que llegan a la app: " + (if (probe.keysSeen.isEmpty()) "ninguno todavía" else probe.keysSeen.joinToString(", ")), 13f, INK, bold = true))
        summary.addView(text((if (probe.longPressSeen) "✓" else "—") + " Pulsación larga de un botón", 13f, if (probe.longPressSeen) GREEN else MUTED, bold = probe.longPressSeen))
        summary.addView(text((if (probe.multiPressSeen) "✓" else "—") + " 3 pulsaciones rápidas de encendido", 13f, if (probe.multiPressSeen) GREEN else MUTED, bold = probe.multiPressSeen))
        root.addView(summary, margins(top = 10))

        root.addView(text("Lo que detecta la app", 12f, MUTED, bold = true), margins(top = 12))
        if (probe.entries.isEmpty()) root.addView(text("Pulsa los botones del reloj…", 13f, MUTED), margins(top = 4))
        probe.entries.forEach { e ->
            root.addView(text("${e.time}  ${e.text}", 12f, if (e.highlight) RED else INK, bold = e.highlight).apply {
                setPadding(0, dp(3), 0, dp(3))
            })
        }
        root.addView(text("Borrar", 14f, NAVY, bold = true).apply {
            gravity = Gravity.CENTER; background = rounded(Color.WHITE, 12, stroke = LINE); minHeight = dp(42)
            setOnClickListener { probe.clear() }
        }, margins(top = 12))

        // Estado del GPS: satélites, precisión y último punto.
        val g = column(padding = 10).apply { background = rounded(Color.WHITE, 14, stroke = LINE) }
        g.addView(text("GPS", 13f, INK, bold = true))
        when {
            !gps.hasPermission -> g.addView(text("Sin permiso de ubicación: actívalo en Ajustes → Aplicaciones → Location4Race → Permisos", 13f, RED, bold = true))
            !gps.gpsOn -> g.addView(text("Ubicación desactivada en el reloj", 13f, RED, bold = true))
            else -> {
                g.addView(text("Satélites: ${gps.used} usados de ${gps.inView} vistos" + if (gps.inView > 0) " · señal máx. ${gps.bestSnr.toInt()} dB" else "", 13f, if (gps.used >= 4) GREEN else AMBER, bold = true))
                val fix = gps.last
                val age = fix?.let { (System.currentTimeMillis() - it.time) / 1000 }
                g.addView(text(if (fix == null) "Sin posición todavía (al aire libre tarda 1-2 min la primera vez)"
                    else "Última posición: hace ${age} s · precisión ±${fix.accuracy.toInt()} m", 13f, if (fix != null && age!! < 10) GREEN else MUTED))
                if (gps.inView == 0) g.addView(text("No ve ningún satélite: sal al exterior, lejos de edificios", 12f, MUTED))
            }
        }
        val sent = app.tracker.lastReportAt
        g.addView(text("Envío al servidor: " + if (sent == null) "aún nada" else "hace ${(System.currentTimeMillis() - sent) / 1000} s", 13f, if (sent != null) GREEN else MUTED), margins(top = 4))
        root.addView(g, margins(top = 12))

        // Actualizar la app desde GitHub (sin navegador).
        val upText = when (updater.state) {
            Updater.State.CHECKING -> "Buscando actualización…"
            Updater.State.DOWNLOADING -> "Descargando versión ${updater.latest}…"
            Updater.State.INSTALLING -> "Instalando… la app se reiniciará sola"
            Updater.State.UP_TO_DATE -> "Ya tienes la última versión"
            Updater.State.ERROR -> "No se pudo actualizar: ${updater.detail}"
            Updater.State.IDLE -> updater.detail
        }
        root.addView(text("Versión instalada: ${updater.current}", 13f, MUTED), margins(top = 16))
        if (upText.isNotEmpty()) root.addView(text(upText, 13f, if (updater.state == Updater.State.ERROR) RED else INK, bold = true), margins(top = 4))
        root.addView(text("Buscar actualización", 14f, Color.WHITE, bold = true).apply {
            gravity = Gravity.CENTER; background = rounded(NAVY, 12); minHeight = dp(42)
            setOnClickListener {
                // Con la app fijada (sin cable) Android no deja abrir su pantalla de instalar: se suelta
                // un momento y se vuelve a fijar sola al volver a la app.
                if (Kiosk.isPinned(this@MainActivity)) runCatching { stopLockTask() }
                updater.checkAndInstall()
            }
        }, margins(top = 6))

        // Wi-Fi y Ajustes sin salir del modo reloj del equipo.
        val sys = row()
        listOf("Wi-Fi" to android.provider.Settings.ACTION_WIFI_SETTINGS, "Ajustes" to android.provider.Settings.ACTION_SETTINGS).forEach { (label, action) ->
            sys.addView(text(label, 14f, NAVY, bold = true).apply {
                gravity = Gravity.CENTER; background = rounded(Color.WHITE, 12, stroke = LINE); minHeight = dp(44)
                setOnClickListener {
                    if (Kiosk.isPinned(this@MainActivity) || Kiosk.isActive(this@MainActivity)) askKioskPin { openSystemScreen(action) }
                    else openSystemScreen(action)
                }
            }, LinearLayout.LayoutParams(0, wrap(), 1f).apply { if (sys.childCount > 0) leftMargin = dp(8) })
        }
        root.addView(sys, margins(top = 16))

        // Sin cable: fijar la app con la función de Android «fijar pantalla».
        if (!Kiosk.isOwner(this)) {
            val pinned = Kiosk.isPinned(this)
            root.addView(text("Modo reloj del equipo (sin cable): " + if (pinned) "activado" else "desactivado", 13f, if (pinned) GREEN else MUTED, bold = true), margins(top = 16))
            root.addView(text(if (pinned) "Salir del modo reloj del equipo" else "Activar modo reloj del equipo", 14f, Color.WHITE, bold = true).apply {
                gravity = Gravity.CENTER; background = rounded(if (pinned) RED else NAVY, 12); minHeight = dp(42)
                setOnClickListener {
                    if (pinned) askKioskPin { Kiosk.unpin(this@MainActivity); signature = ""; render() }
                    else { Kiosk.pin(this@MainActivity); signature = ""; render() }
                }
            }, margins(top = 6))
            root.addView(text("Android preguntará si quieres fijar la app: acepta. Para que al encender salga Location4Race, elígela como pantalla de inicio «Siempre».", 12f, MUTED), margins(top = 4))
        }

        // Modo reloj del equipo (solo si la app es la propietaria del reloj).
        if (Kiosk.isOwner(this)) {
            val active = Kiosk.isActive(this)
            root.addView(text("Modo reloj del equipo: " + if (active) "activado" else "en pausa", 13f, if (active) GREEN else AMBER, bold = true), margins(top = 16))
            root.addView(text(if (active) "Salir del modo reloj del equipo" else "Volver al modo reloj del equipo", 14f, Color.WHITE, bold = true).apply {
                gravity = Gravity.CENTER; background = rounded(if (active) RED else NAVY, 12); minHeight = dp(42)
                setOnClickListener { if (active) askKioskPin { Kiosk.pause(this@MainActivity); signature = ""; render() } else { Kiosk.resume(this@MainActivity); signature = ""; render() } }
            }, margins(top = 6))
        }
        addPowerButton(root)
        scroll.removeAllViews()
        scroll.addView(root)
    }

    /** Código del equipo con teclado propio (en el reloj el teclado de Android no siempre sale). */
    private fun askKioskPin(onOk: () -> Unit) {
        var code = ""
        val display = text("····", 26f, INK, bold = true).apply { gravity = Gravity.CENTER; letterSpacing = 0.3f }
        val box = column(padding = 8)
        box.addView(display, margins())
        lateinit var dialog: android.app.AlertDialog
        fun refresh() { display.text = if (code.isEmpty()) "····" else "•".repeat(code.length) }
        val keys = listOf("1", "2", "3", "4", "5", "6", "7", "8", "9", "⌫", "0", "OK")
        keys.chunked(3).forEach { rowKeys ->
            val r = row()
            rowKeys.forEach { k ->
                r.addView(text(k, 20f, if (k == "OK") Color.WHITE else INK, bold = true).apply {
                    gravity = Gravity.CENTER; minHeight = dp(46)
                    background = rounded(if (k == "OK") NAVY else Color.WHITE, 12, stroke = LINE)
                    setOnClickListener {
                        when (k) {
                            "⌫" -> code = code.dropLast(1)
                            "OK" -> {
                                if (code == Kiosk.EXIT_PIN) { dialog.dismiss(); onOk() }
                                else { code = ""; display.text = "Código incorrecto"; return@setOnClickListener }
                            }
                            else -> if (code.length < 6) code += k
                        }
                        refresh()
                    }
                }, LinearLayout.LayoutParams(0, wrap(), 1f).apply { setMargins(dp(3), dp(3), dp(3), dp(3)) })
            }
            box.addView(r)
        }
        dialog = android.app.AlertDialog.Builder(this).setView(android.widget.ScrollView(this).apply { addView(box) }).create()
        dialog.show()
    }

    /** Abre una pantalla de Ajustes soltando la app fijada un momento (vuelve a fijarse sola al volver). */
    private fun openSystemScreen(action: String) {
        powerOffUntil = System.currentTimeMillis() + 120_000
        runCatching { stopLockTask() }
        runCatching { startActivity(Intent(action).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
    }

    // ---------------------------------------------------------------- Sin dar de alta

    /** Solo el identificador, para copiarlo o enviarlo; cambia solo al darlo de alta. */
    private fun renderPending() {
        val inbox = app.inbox
        val copied = System.currentTimeMillis() < copiedUntil
        val sig = "pending|${inbox.online}|$copied|${app.tracker.deviceId}"
        if (sig == signature) return
        signature = sig
        val root = column(padding = 16).apply { gravity = Gravity.CENTER_HORIZONTAL }
        root.addView(text("Location4Race", 20f, INK, bold = true).apply { gravity = Gravity.CENTER }.also { secretEntry(it) }, margins(top = 8))
        root.addView(text("Pendiente de alta", 15f, AMBER, bold = true).apply { gravity = Gravity.CENTER }, margins(top = 4))
        val id = app.tracker.deviceId
        val card = column(padding = 14).apply { background = rounded(Color.WHITE, 18, stroke = LINE); gravity = Gravity.CENTER_HORIZONTAL }
        card.addView(text("Tu identificador", 12f, MUTED, bold = true).apply { gravity = Gravity.CENTER })
        card.addView(text(id, 16f, NAVY, bold = true).apply {
            typeface = Typeface.MONOSPACE; gravity = Gravity.CENTER; setTextIsSelectable(true); setPadding(0, dp(6), 0, dp(6))
        }, margins())
        card.addView(text(if (copied) "✓  Copiado" else "Copiar", 16f, Color.WHITE, bold = true).apply {
            gravity = Gravity.CENTER; background = rounded(NAVY, 14); minHeight = dp(48)
            setOnClickListener {
                (getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("ID", id))
                performHapticFeedback(android.view.HapticFeedbackConstants.CONFIRM)
                copiedUntil = System.currentTimeMillis() + 1500
                render()
            }
        }, margins(top = 6))
        card.addView(text("Enviar", 16f, NAVY, bold = true).apply {
            gravity = Gravity.CENTER; background = rounded(Color.WHITE, 14, stroke = LINE); minHeight = dp(48)
            setOnClickListener {
                val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, "Identificador de Location4Race: $id")
                runCatching { startActivity(Intent.createChooser(send, "Enviar identificador")) }
            }
        }, margins(top = 8))
        root.addView(card, margins(top = 14))
        root.addView(text("Entrega este identificador al administrador del equipo para que te dé de alta en Track4Race como corredor/a o como staff.", 13f, MUTED).apply { gravity = Gravity.CENTER }, margins(top = 14))
        root.addView(text(if (inbox.online) "Comprobando… cambiará sola al darte de alta" else "Sin conexión: se comprobará al recuperarla", 12f, MUTED).apply { gravity = Gravity.CENTER }, margins(top = 10))
        addPowerButton(root)
        scroll.removeAllViews()
        scroll.addView(root)
    }

    // ---------------------------------------------------------------- Staff: antes de salir y en carrera

    private fun lastDirectorMessage(large: Boolean): View? {
        val inbox = app.inbox
        val m = inbox.messages.lastOrNull { !it.fromStaff } ?: return null
        val card = column(padding = 12).apply { background = rounded(Color.WHITE, 16, stroke = if (m.read) LINE else RED) }
        card.addView(text(m.author.ifEmpty { "Dirección" }, 11f, MUTED, bold = true))
        if (m.text.isNotEmpty()) card.addView(text(m.text, if (large) 22f else 16f, INK, bold = true))
        if (m.kind == "voice") {
            val playing = inbox.playingId == m.id
            card.addView(text(if (playing) "■  Parar" else "▶  Escuchar mensaje de voz", 15f, RED, bold = true).apply {
                setPadding(0, dp(6), 0, dp(2))
                setOnClickListener { inbox.togglePlay(m); signature = ""; render() }
            })
        }
        return card
    }

    private fun renderStaffHome() {
        val inbox = app.inbox
        val gps = app.tracker.hasLocationPermission() && app.tracker.isGpsEnabled
        val sig = "staffhome|${staffSignature()}|${inbox.memberName}|${inbox.role}|${inbox.messages.lastOrNull()?.id}|${inbox.playingId}|${inbox.online}|$gps|${app.tracker.message}"
        if (sig == signature) return
        signature = sig
        val root = column(padding = 14)
        val header = row().apply { gravity = Gravity.CENTER_VERTICAL }
        header.addView(text("Location4Race", 17f, INK, bold = true).also { secretEntry(it) }, LinearLayout.LayoutParams(0, wrap(), 1f))
        header.addView(text("STAFF", 12f, Color.WHITE, bold = true).apply { background = rounded(RED, 99); setPadding(dp(10), dp(4), dp(10), dp(4)) })
        root.addView(header)
        val who = column(padding = 12).apply { background = rounded(Color.WHITE, 16, stroke = LINE) }
        who.addView(text(inbox.memberName.ifEmpty { "Miembro del staff" }, 18f, INK, bold = true))
        if (inbox.role.isNotEmpty()) who.addView(text(inbox.role, 13f, MUTED))
        root.addView(who, margins(top = 10))
        addStaffEntry(root)
        if (inbox.banner == null) lastDirectorMessage(false)?.let { root.addView(it, margins(top = 10)) }
        val checks = column(padding = 12).apply { background = rounded(NAVY, 16) }
        checks.addView(text((if (gps) "✓" else "!") + "  GPS", 14f, Color.WHITE))
        checks.addView(text((if (inbox.online) "✓  Conectado con Track4Race" else "!  Sin cobertura"), 14f, Color.WHITE).apply { setPadding(0, dp(4), 0, 0) })
        if (!app.tracker.isGpsEnabled && app.tracker.hasLocationPermission()) {
            checks.setOnClickListener { startActivity(Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS)) }
        }
        root.addView(checks, margins(top = 10))
        root.addView(text("▶  Iniciar seguimiento", 17f, Color.WHITE, bold = true).apply {
            gravity = Gravity.CENTER; background = rounded(NAVY, 16); minHeight = dp(56)
            setOnClickListener { startPressed() }
        }, margins(top = 14))
        root.addView(text("Al iniciarlo, la dirección te ve en el mapa de Track4Race.", 12f, MUTED).apply { gravity = Gravity.CENTER }, margins(top = 6))
        addPowerButton(root)
        scroll.removeAllViews()
        scroll.addView(root)
    }

    private lateinit var staffClock: TextView
    private lateinit var staffSent: TextView

    private fun renderStaffRace() {
        val inbox = app.inbox
        val sig = "staffrace|${staffSignature()}|${inbox.messages.lastOrNull()?.id}|${inbox.messages.lastOrNull()?.read}|${inbox.playingId}|${inbox.online}|${inbox.quick}"
        if (sig != signature) {
            signature = sig
            val y = scroll.scrollY
            val root = column(padding = 12)
            val top = row().apply { gravity = Gravity.CENTER_VERTICAL }
            top.addView(text("● EN DIRECTO", 13f, GREEN, bold = true).apply {
                background = rounded(GREEN_SOFT, 99); setPadding(dp(10), dp(5), dp(10), dp(5))
            })
            top.addView(View(this), LinearLayout.LayoutParams(0, 1, 1f))
            staffClock = text("0:00:00", 18f, INK, bold = true)
            top.addView(staffClock)
            root.addView(top)
            val last = lastDirectorMessage(true) ?: text("Aquí verás lo que te escriba la dirección.", 13f, MUTED).apply {
                background = rounded(Color.WHITE, 16); setPadding(dp(12), dp(14), dp(12), dp(14))
            }
            root.addView(last, margins(top = 10))
            root.addView(holdToTalk(large = true), margins(top = 10))
            inbox.quick.chunked(2).forEach { pair ->
                val r = row()
                pair.forEach { phrase ->
                    r.addView(text(phrase, 14f, Color.WHITE, bold = true).apply {
                        gravity = Gravity.CENTER; background = rounded(RED, 14); minHeight = dp(46); setPadding(dp(6), dp(4), dp(6), dp(4))
                        setOnClickListener {
                            performHapticFeedback(android.view.HapticFeedbackConstants.CONFIRM)
                            inbox.send(phrase, "quick"); signature = ""; render()
                        }
                    }, LinearLayout.LayoutParams(0, wrap(), 1f).apply { if (r.childCount > 0) leftMargin = dp(6) })
                }
                if (pair.size == 1) r.addView(View(this), LinearLayout.LayoutParams(0, 1, 1f).apply { leftMargin = dp(6) })
                root.addView(r, margins(top = 6))
            }
            val entry = column()
            addStaffEntry(entry)
            root.addView(entry)
            val status = row().apply { background = rounded(Color.WHITE, 14, stroke = LINE); setPadding(dp(12), dp(10), dp(12), dp(10)) }
            status.addView(text("Posición enviada", 13f, INK), LinearLayout.LayoutParams(0, wrap(), 1f))
            staffSent = text("", 13f, GREEN, bold = true)
            status.addView(staffSent)
            root.addView(status, margins(top = 10))
            root.addView(HoldToStop(this) { app.stopTracking(); show(Screen.Home) }, LinearLayout.LayoutParams(match(), dp(56)).apply { topMargin = dp(12) })
            scroll.removeAllViews()
            scroll.addView(root)
            scroll.post { scroll.scrollTo(0, y) }
        }
        val now = System.currentTimeMillis()
        val start = app.tracker.session * 1000
        val s = if (start > 0) maxOf(0L, (now - start) / 1000) else 0L
        staffClock.text = String.format("%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
        val lastSent = app.tracker.lastReportAt
        staffSent.text = if (lastSent == null) "Buscando GPS…" else {
            val ago = (now - lastSent) / 1000
            if (ago < 60) "hace $ago s" else "hace ${ago / 60} min"
        }
        staffSent.setTextColor(if (lastSent != null && now - lastSent <= 15_000) GREEN else AMBER)
    }

    // ---------------------------------------------------------------- Staff: mensajes con la dirección

    private fun staffSignature(): String {
        val inbox = app.inbox
        return "${inbox.access}|${inbox.unread}|${inbox.outgoing.map { it.id + it.error }}|${inbox.banner?.id}"
    }

    /** Aviso del último mensaje y botón «Mensajes» (solo si el reloj es de staff). */
    private fun addStaffEntry(root: LinearLayout) {
        val inbox = app.inbox
        if (inbox.access != StaffInbox.Access.STAFF) return
        inbox.banner?.let { message ->
            val card = column(padding = 12).apply { background = rounded(Color.WHITE, 16, stroke = RED) }
            card.addView(text(message.author.ifEmpty { "Dirección" }, 12f, MUTED, bold = true))
            card.addView(text(if (message.kind == "voice" && message.text.isEmpty()) "🔊 Mensaje de voz" else message.text, 17f, INK, bold = true))
            card.addView(text("Toca para abrir y responder", 12f, RED, bold = true).apply { setPadding(0, dp(4), 0, 0) })
            card.setOnClickListener { show(Screen.Messages) }
            root.addView(card, margins(top = 10))
        }
        val label = buildString {
            append("💬  Mensajes")
            if (inbox.unread > 0) append("  ·  ${inbox.unread} nuevo${if (inbox.unread > 1) "s" else ""}")
            if (inbox.outgoing.any { it.error != null }) append("  ·  ¡No enviado!")
            else if (inbox.outgoing.isNotEmpty()) append("  ·  ⏳")
        }
        root.addView(text(label, 16f, Color.WHITE, bold = true).apply {
            gravity = Gravity.CENTER
            background = rounded(RED, 16)
            minHeight = dp(52)
            setOnClickListener { show(Screen.Messages) }
        }, margins(top = 10))
    }

    // ---------------------------------------------------------------- Voz: mantener pulsado para hablar

    private val talkButtons = mutableListOf<TextView>()
    private var talkCancelling = false

    /** Botón «mantén pulsado para hablar»: al soltar se envía; arrastrando fuera se cancela. */
    @SuppressLint("ClickableViewAccessibility")
    private fun holdToTalk(large: Boolean): TextView {
        val idle = if (large) "🎤  Mantén pulsado para hablar" else "🎤  Mantén para hablar"
        val button = text(idle, if (large) 16f else 14f, Color.WHITE, bold = true).apply {
            gravity = Gravity.CENTER
            background = rounded(if (large) NAVY else RED, 16)
            minHeight = dp(if (large) 56 else 48)
            tag = idle
            contentDescription = "Mantén pulsado para grabar un mensaje de voz"
        }
        button.setOnTouchListener { v, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
                        requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), REQUEST_MIC)
                        return@setOnTouchListener true
                    }
                    talkCancelling = false
                    if (voice.start()) {
                        v.performHapticFeedback(android.view.HapticFeedbackConstants.LONG_PRESS)
                        talkButtons.clear(); talkButtons += button
                        updateRecording()
                    }
                }
                MotionEvent.ACTION_MOVE -> {
                    val outside = event.y < -dp(60) || event.y > v.height + dp(60) || event.x < -dp(40) || event.x > v.width + dp(40)
                    if (outside != talkCancelling) { talkCancelling = outside; updateRecording() }
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    if (voice.isRecording) {
                        if (talkCancelling || event.actionMasked == MotionEvent.ACTION_CANCEL) voice.cancel()
                        else voice.finish()?.let { (file, seconds) ->
                            v.performHapticFeedback(android.view.HapticFeedbackConstants.CONFIRM)
                            app.inbox.sendVoice(file, seconds)
                        }
                        talkButtons.clear()
                        talkCancelling = false
                        signature = ""
                        render()
                    }
                }
            }
            true
        }
        return button
    }

    private fun updateRecording() {
        val button = talkButtons.firstOrNull() ?: return
        if (!voice.isRecording) { button.text = button.tag as? String; return }
        val s = voice.seconds
        if (s >= VoiceRecorder.MAX_SECONDS) {
            voice.finish()?.let { (file, seconds) -> app.inbox.sendVoice(file, seconds) }
            talkButtons.clear(); signature = ""; render(); return
        }
        button.text = if (talkCancelling) "Suelta para cancelar" else "● Grabando $s s · suelta para enviar"
        button.background = rounded(if (talkCancelling) MUTED else RED, 16)
    }

    private fun renderMessages() {
        val inbox = app.inbox
        val sig = "msgs|${inbox.messages.map { "${it.id}${it.read}${it.delivered}" }}|${inbox.outgoing.map { it.id + it.error }}|${inbox.playingId}|${inbox.online}|${inbox.quick}"
        if (sig == signature) return
        val atBottom = signature.isEmpty() || scroll.scrollY + scroll.height >= (scroll.getChildAt(0)?.height ?: 0) - dp(40)
        signature = sig
        val root = column(padding = 12)
        val header = row().apply { gravity = Gravity.CENTER_VERTICAL }
        header.addView(text("‹ Volver", 14f, NAVY, bold = true).apply {
            setPadding(0, dp(6), dp(12), dp(6))
            setOnClickListener { show(if (app.tracker.isTracking) Screen.Race else Screen.Home) }
        })
        header.addView(text("Mensajes", 17f, INK, bold = true), LinearLayout.LayoutParams(0, wrap(), 1f))
        root.addView(header)
        if (!inbox.online) {
            root.addView(text("Sin cobertura: se enviará al recuperar la señal", 12f, AMBER, bold = true).apply {
                background = rounded(RED_SOFT, 10); setPadding(dp(8), dp(6), dp(8), dp(6))
            }, margins(top = 6))
        }
        if (inbox.messages.isEmpty() && inbox.outgoing.isEmpty()) {
            root.addView(text("Aún no hay mensajes en esta carrera.", 14f, MUTED).apply { gravity = Gravity.CENTER }, margins(top = 20))
        }
        val time = { iso: String -> iso.substringAfter('T', "").take(5).let { utc ->
            runCatching {
                val instant = java.time.Instant.parse(iso)
                java.time.format.DateTimeFormatter.ofPattern("HH:mm").withZone(java.time.ZoneId.systemDefault()).format(instant)
            }.getOrDefault(utc)
        } }
        inbox.messages.forEach { m ->
            val bubble = column(padding = 10).apply { background = rounded(if (m.fromStaff) NAVY else Color.WHITE, 14, stroke = if (m.fromStaff) null else LINE) }
            val fg = if (m.fromStaff) Color.WHITE else INK
            if (!m.fromStaff && m.author.isNotEmpty()) bubble.addView(text(m.author, 11f, MUTED, bold = true))
            if (m.kind == "voice") {
                val playing = inbox.playingId == m.id
                val secs = m.duration?.let { " · ${it.toInt()} s" } ?: ""
                bubble.addView(text(if (playing) "■  Parar" else "▶  Escuchar$secs", 15f, if (m.fromStaff) Color.WHITE else RED, bold = true).apply {
                    setPadding(0, dp(4), 0, dp(4))
                    setOnClickListener { inbox.togglePlay(m); signature = ""; render() }
                })
            }
            if (m.text.isNotEmpty()) bubble.addView(text(m.text, 15f, fg, bold = m.kind == "quick"))
            val ticks = if (m.fromStaff) (if (m.read) "  ✓✓" else "  ✓") else ""
            bubble.addView(text(time(m.createdAt) + ticks, 10f, fg).apply { alpha = 0.7f })
            root.addView(bubble, LinearLayout.LayoutParams(wrap(), wrap()).apply {
                topMargin = dp(6); gravity = if (m.fromStaff) Gravity.END else Gravity.START
                if (m.fromStaff) leftMargin = dp(24) else rightMargin = dp(24)
            })
        }
        inbox.outgoing.forEach { o ->
            val bubble = column(padding = 10).apply { background = rounded(if (o.error != null) RED else NAVY, 14); alpha = if (o.error != null) 1f else 0.6f }
            val label = if (o.kind == "voice") "🔊 Mensaje de voz" + (o.duration?.let { " · ${it.toInt()} s" } ?: "") else o.text
            bubble.addView(text(label, 15f, Color.WHITE, bold = o.kind != "text"))
            if (o.error != null) {
                bubble.addView(text("No enviado: ${o.error}", 12f, Color.WHITE, bold = true))
                val actions = row()
                actions.addView(text("Reintentar", 14f, Color.WHITE, bold = true).apply {
                    setPadding(0, dp(8), dp(16), dp(4)); setOnClickListener { inbox.retry(o.id); signature = ""; render() }
                })
                actions.addView(text("Borrar", 14f, Color.WHITE, bold = true).apply {
                    setPadding(0, dp(8), 0, dp(4)); setOnClickListener { inbox.discard(o.id); signature = ""; render() }
                })
                bubble.addView(actions)
            } else bubble.addView(text("⏳ pendiente", 10f, Color.WHITE))
            root.addView(bubble, LinearLayout.LayoutParams(wrap(), wrap()).apply { topMargin = dp(6); gravity = Gravity.END; leftMargin = dp(24) })
        }

        root.addView(holdToTalk(large = false), margins(top = 14))

        // Respuestas rápidas: un toque y se envía.
        root.addView(text("Respuesta rápida", 12f, MUTED, bold = true), margins(top = 14))
        inbox.quick.forEach { phrase ->
            root.addView(text(phrase, 15f, Color.WHITE, bold = true).apply {
                gravity = Gravity.CENTER
                background = rounded(RED, 14)
                minHeight = dp(44)
                setOnClickListener {
                    performHapticFeedback(android.view.HapticFeedbackConstants.CONFIRM)
                    inbox.send(phrase, "quick"); signature = ""; render()
                }
            }, margins(top = 6))
        }
        val input = EditText(this).apply {
            hint = "Escribe un mensaje…"
            textSize = 15f
            setSingleLine(true)
            imeOptions = EditorInfo.IME_ACTION_SEND
            background = rounded(Color.WHITE, 14, stroke = LINE)
            setPadding(dp(12), dp(10), dp(12), dp(10))
        }
        val sendText = {
            val value = input.text.toString()
            if (value.isNotBlank()) { inbox.send(value); input.setText(""); signature = ""; render() }
        }
        input.setOnEditorActionListener { _, action, _ -> if (action == EditorInfo.IME_ACTION_SEND) { sendText(); true } else false }
        root.addView(input, margins(top = 10))
        root.addView(text("Enviar texto", 15f, Color.WHITE, bold = true).apply {
            gravity = Gravity.CENTER; background = rounded(NAVY, 14); minHeight = dp(44)
            setOnClickListener { sendText() }
        }, margins(top = 6))

        scroll.removeAllViews()
        scroll.addView(root)
        if (atBottom) scroll.post { scroll.fullScroll(View.FOCUS_DOWN) }
    }

    /** Detener solo tras mantener pulsado 1,2 s: evita pararlo con un roce. */
    private class HoldToStop(context: Context, val onStop: () -> Unit) : View(context) {
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        private val density = context.resources.displayMetrics.density
        private var pressedAt = 0L
        private val tick = object : Runnable {
            override fun run() {
                invalidate()
                if (pressedAt == 0L) return
                if (System.currentTimeMillis() - pressedAt >= 1200) {
                    pressedAt = 0L
                    performHapticFeedback(android.view.HapticFeedbackConstants.LONG_PRESS)
                    onStop()
                } else postDelayed(this, 16)
            }
        }

        init { contentDescription = "Mantén pulsado para detener el seguimiento" }

        @SuppressLint("ClickableViewAccessibility")
        override fun onTouchEvent(event: MotionEvent): Boolean {
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> { pressedAt = System.currentTimeMillis(); post(tick) }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> { pressedAt = 0L; invalidate() }
            }
            return true
        }

        override fun onDraw(canvas: Canvas) {
            val r = 16 * density
            val rect = RectF(density, density, width - density, height - density)
            paint.style = Paint.Style.FILL; paint.color = Color.WHITE
            canvas.drawRoundRect(rect, r, r, paint)
            if (pressedAt != 0L) {
                val f = ((System.currentTimeMillis() - pressedAt) / 1200f).coerceIn(0f, 1f)
                paint.color = RED_SOFT
                canvas.drawRoundRect(RectF(rect.left, rect.top, rect.left + rect.width() * f, rect.bottom), r, r, paint)
            }
            paint.style = Paint.Style.STROKE; paint.strokeWidth = 2 * density; paint.color = RED
            canvas.drawRoundRect(rect, r, r, paint)
            paint.style = Paint.Style.FILL; paint.textSize = 15 * density; paint.typeface = Typeface.DEFAULT_BOLD
            paint.textAlign = Paint.Align.CENTER
            canvas.drawText("■  Mantén pulsado para detener", width / 2f, height / 2f + 5 * density, paint)
        }
    }

    // ---------------------------------------------------------------- Permisos

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        when (requestCode) {
            REQUEST_START -> beginTracking()
            REQUEST_MIC -> { signature = ""; render() }
            REQUEST_SCAN -> { app.sensors.startScan(120_000); signature = ""; render() }
        }
    }

    // ---------------------------------------------------------------- Ayudas de diseño

    private fun dp(v: Int) = (v * resources.displayMetrics.density).toInt()
    private fun wrap() = LinearLayout.LayoutParams.WRAP_CONTENT
    private fun match() = LinearLayout.LayoutParams.MATCH_PARENT

    private fun column(padding: Int = 0) = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        setPadding(dp(padding), dp(padding), dp(padding), dp(padding))
    }

    private fun row() = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }

    private fun text(value: String, size: Float, color: Int, bold: Boolean = false) = TextView(this).apply {
        text = value
        textSize = size
        setTextColor(color)
        if (bold) setTypeface(typeface, Typeface.BOLD)
    }

    private fun margins(top: Int = 0) = LinearLayout.LayoutParams(match(), wrap()).apply { topMargin = dp(top) }

    private fun rounded(fill: Int, radius: Int, stroke: Int? = null, dashed: Boolean = false) = GradientDrawable().apply {
        setColor(fill)
        cornerRadius = dp(radius).toFloat()
        if (stroke != null) {
            if (dashed) setStroke(dp(2), stroke, dp(6).toFloat(), dp(4).toFloat()) else setStroke(dp(1), stroke)
        }
    }

    companion object {
        const val EXTRA_MESSAGES = "open-messages"
        const val EXTRA_ALERT = "open-alert"
        const val EXTRA_POWER = "power-off"
        private const val REQUEST_START = 1
        private const val REQUEST_SCAN = 2
        private const val REQUEST_MIC = 3
        private const val NAVY = 0xFF14305E.toInt()
        private const val NAVY_SOFT = 0xFFE4ECF8.toInt()
        private const val GROUND = 0xFFF3F5F9.toInt()
        private const val INK = 0xFF0F1B2D.toInt()
        private const val MUTED = 0xFF5B6577.toInt()
        private const val LINE = 0xFFE3E8F0.toInt()
        private const val GREEN = 0xFF1E7F4F.toInt()
        private const val GREEN_SOFT = 0xFFE3F4EC.toInt()
        private const val RED = 0xFFC2253A.toInt()
        private const val RED_SOFT = 0xFFFBE7EA.toInt()
        private const val AMBER = 0xFFB45309.toInt()
    }
}
