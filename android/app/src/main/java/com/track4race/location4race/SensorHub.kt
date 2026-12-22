package com.track4race.location4race

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.Context
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/**
 * Sensores Bluetooth de ciclismo: pulso (180D), cadencia (1816) y potencia
 * (1818). Todo el estado vive en el hilo principal; las respuestas del
 * Bluetooth se pasan a él.
 */
@SuppressLint("MissingPermission") // Se comprueba con hasPermission() antes de cada llamada.
class SensorHub(private val context: Context) {
    enum class Metric(val service: UUID, val characteristic: UUID, val kind: String) {
        HEART(uuid16("180D"), uuid16("2A37"), "heart"),
        CADENCE(uuid16("1816"), uuid16("2A5B"), "cadence"),
        POWER(uuid16("1818"), uuid16("2A63"), "power"),
    }

    data class Found(val name: String, val rssi: Int, val kinds: Set<String>, val seenAt: Long)
    private data class Reading(val value: Int, val at: Long)
    private data class CrankState(val event: CyclingMeasurements.CrankEvent, val changedAt: Long)

    private val main = Handler(Looper.getMainLooper())
    private val prefs = context.getSharedPreferences("sensors", Context.MODE_PRIVATE)
    private val adapter: BluetoothAdapter? =
        (context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter

    val discovered = mutableMapOf<String, Found>()
    val names = mutableMapOf<String, String>()
    val selected = mutableSetOf<String>()
    val connected = mutableSetOf<String>()
    private val knownKinds = mutableMapOf<String, MutableSet<String>>()
    var isScanning = false
        private set
    var status = "Busca sensores Bluetooth cercanos."
        private set

    private val gatts = mutableMapOf<String, BluetoothGatt>()
    private val readings = mutableMapOf<String, MutableMap<String, Reading>>() // dirección -> clave -> lectura
    private val cranks = mutableMapOf<String, CrankState>() // "dirección|métrica"
    private val windows = mutableMapOf<String, AverageWindow>()
    private var stopScanAt = 0L

    // Pulso del propio reloj, como respaldo si no hay banda.
    private val sensorManager = context.getSystemService(Context.SENSOR_SERVICE) as? SensorManager
    private var watchHeart: Reading? = null
    private val watchListener = object : SensorEventListener {
        override fun onSensorChanged(event: SensorEvent) {
            val bpm = event.values.firstOrNull()?.toInt() ?: return
            if (bpm in 30..230) {
                watchHeart = Reading(bpm, now())
                record("heart.watch", bpm)
            }
        }
        override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
    }

    init {
        prefs.getString("selected", null)?.let { json ->
            runCatching {
                val obj = JSONObject(json)
                obj.keys().forEach { address ->
                    val entry = obj.getJSONObject(address)
                    selected += address
                    names[address] = entry.optString("name", "Sensor Bluetooth")
                    val kinds = entry.optJSONArray("kinds") ?: JSONArray()
                    knownKinds[address] = (0 until kinds.length()).map { kinds.getString(it) }.toMutableSet()
                }
            }
        }
        if (selected.isNotEmpty()) main.postDelayed({ reconnectAll() }, 500)
    }

    // ---- Estado y permisos ----

    fun hasPermission(): Boolean =
        if (Build.VERSION.SDK_INT >= 31) {
            granted(Manifest.permission.BLUETOOTH_SCAN) && granted(Manifest.permission.BLUETOOTH_CONNECT)
        } else {
            granted(Manifest.permission.ACCESS_FINE_LOCATION)
        }

    private fun granted(p: String) = context.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED

    /** Mismos nombres que en iPhone: los usa Track4Race. */
    val bluetoothState: String
        get() = when {
            adapter == null -> "unsupported"
            !hasPermission() -> "unauthorized"
            adapter.isEnabled -> "poweredOn"
            else -> "poweredOff"
        }

    fun kinds(address: String): Set<String> = (knownKinds[address] ?: emptySet()) + (discovered[address]?.kinds ?: emptySet())

    private fun learn(kind: String, address: String) {
        val set = knownKinds.getOrPut(address) { mutableSetOf() }
        if (set.add(kind)) save()
    }

    private fun save() {
        val obj = JSONObject()
        selected.forEach { address ->
            obj.put(address, JSONObject().apply {
                put("name", names[address] ?: "Sensor Bluetooth")
                put("kinds", JSONArray((knownKinds[address] ?: emptySet<String>()).sorted()))
            })
        }
        prefs.edit().putString("selected", obj.toString()).apply()
    }

    // ---- Búsqueda ----

    private val scanCallback = object : ScanCallback() {
        override fun onScanResult(callbackType: Int, result: ScanResult) {
            val uuids = result.scanRecord?.serviceUuids?.map { it.uuid } ?: emptyList()
            val kinds = Metric.values().filter { it.service in uuids }.map { it.kind }.toSet()
            val name = result.scanRecord?.deviceName ?: result.device.name ?: "Sensor Bluetooth"
            val address = result.device.address
            main.post {
                discovered[address] = Found(name, result.rssi, kinds, now())
                if (!names.containsKey(address) || names[address] == "Sensor Bluetooth") names[address] = name
            }
        }

        override fun onScanFailed(errorCode: Int) {
            main.post { isScanning = false; status = "No se pudo buscar (error $errorCode)." }
        }
    }

    fun startScan(durationMs: Long = 30_000) {
        val scanner = adapter?.bluetoothLeScanner
        if (scanner == null || !hasPermission() || adapter?.isEnabled != true) {
            status = if (adapter?.isEnabled == false) "Activa el Bluetooth." else "Falta el permiso de Bluetooth."
            return
        }
        stopScanAt = now() + durationMs
        if (isScanning) return
        val filters = Metric.values().map { ScanFilter.Builder().setServiceUuid(ParcelUuid(it.service)).build() }
        val settings = ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build()
        try {
            scanner.startScan(filters, settings, scanCallback)
            isScanning = true
            status = "Buscando sensores…"
            main.postDelayed(::checkScanTimeout, 1000)
        } catch (e: Exception) {
            status = "No se pudo buscar: ${e.message}"
        }
    }

    private fun checkScanTimeout() {
        if (!isScanning) return
        if (now() >= stopScanAt) stopScan() else main.postDelayed(::checkScanTimeout, 1000)
    }

    fun stopScan() {
        if (!isScanning) return
        isScanning = false
        try { adapter?.bluetoothLeScanner?.stopScan(scanCallback) } catch (_: Exception) {}
        status = "Búsqueda terminada."
    }

    // ---- Conexión ----

    fun connect(address: String) {
        selected += address
        discovered[address]?.kinds?.forEach { learn(it, address) }
        save()
        open(address)
    }

    /** El de más señal de cada tipo (orden remota "pairBest"). */
    fun connectBest() {
        val chosen = mutableSetOf<String>()
        for (metric in Metric.values()) {
            if (selected.any { metric.kind in kinds(it) }) continue
            val candidates = discovered.filter { metric.kind in it.value.kinds && now() - it.value.seenAt < 60_000 && it.key !in selected }
                .entries.sortedByDescending { it.value.rssi }.map { it.key }
            val best = candidates.firstOrNull() ?: continue
            chosen += best
            // Pedales dobles: vincular también el otro pedal de la pareja.
            if (metric.kind == "power") {
                val others = candidates.drop(1)
                PedalPower.partnerIndex(names[best] ?: "", others.map { names[it] ?: "" })?.let { chosen += others[it] }
            }
        }
        chosen.forEach(::connect)
    }

    fun forget(address: String) {
        selected -= address
        connected -= address
        readings -= address
        gatts.remove(address)?.let { runCatching { it.disconnect(); it.close() } }
        save()
    }

    fun forgetAll() = selected.toList().forEach(::forget)

    private fun reconnectAll() = selected.forEach(::open)

    private fun open(address: String) {
        if (!hasPermission() || adapter?.isEnabled != true || gatts.containsKey(address)) return
        val device: BluetoothDevice = try { adapter.getRemoteDevice(address) } catch (_: Exception) { return }
        status = "Conectando con ${names[address] ?: "el sensor"}…"
        val gatt = if (Build.VERSION.SDK_INT >= 23) {
            device.connectGatt(context, false, GattCallback(address), BluetoothDevice.TRANSPORT_LE)
        } else {
            device.connectGatt(context, false, GattCallback(address))
        }
        if (gatt != null) gatts[address] = gatt
    }

    private inner class GattCallback(val address: String) : BluetoothGattCallback() {
        private val pending = ArrayDeque<BluetoothGattDescriptor>()

        override fun onConnectionStateChange(gatt: BluetoothGatt, status: Int, newState: Int) {
            if (newState == BluetoothProfile.STATE_CONNECTED) {
                gatt.requestConnectionPriority(BluetoothGatt.CONNECTION_PRIORITY_BALANCED)
                gatt.discoverServices()
            } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                main.post {
                    connected -= address
                    if (gatts[address] === gatt) gatts.remove(address)
                    runCatching { gatt.close() }
                    // Sigue intentándolo mientras esté vinculado.
                    if (address in selected) main.postDelayed({ if (address in selected) open(address) }, 3000)
                }
            }
        }

        @Suppress("DEPRECATION")
        override fun onServicesDiscovered(gatt: BluetoothGatt, status: Int) {
            for (metric in Metric.values()) {
                val characteristic = gatt.getService(metric.service)?.getCharacteristic(metric.characteristic) ?: continue
                main.post { learn(metric.kind, address) }
                gatt.setCharacteristicNotification(characteristic, true)
                characteristic.getDescriptor(CCCD)?.let {
                    it.value = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
                    pending.addLast(it)
                }
            }
            main.post {
                connected += address
                this@SensorHub.status = "${names[address] ?: "Sensor"} conectado."
            }
            writeNext(gatt)
        }

        @Suppress("DEPRECATION")
        private fun writeNext(gatt: BluetoothGatt) {
            val next = pending.removeFirstOrNull() ?: return
            if (!gatt.writeDescriptor(next)) writeNext(gatt)
        }

        override fun onDescriptorWrite(gatt: BluetoothGatt, descriptor: BluetoothGattDescriptor, status: Int) = writeNext(gatt)

        // Android 13+ llama a este; los anteriores, al de abajo.
        override fun onCharacteristicChanged(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic, value: ByteArray) {
            handle(characteristic.uuid, value.copyOf())
        }

        @Deprecated("Android 12 y anteriores")
        @Suppress("DEPRECATION")
        override fun onCharacteristicChanged(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic) {
            characteristic.value?.let { handle(characteristic.uuid, it.copyOf()) }
        }

        private fun handle(uuid: UUID, bytes: ByteArray) = main.post { measurement(address, uuid, bytes) }
    }

    // ---- Lecturas ----

    private fun measurement(address: String, uuid: UUID, bytes: ByteArray) {
        val t = now()
        val samples = readings.getOrPut(address) { mutableMapOf() }
        when (uuid) {
            Metric.HEART.characteristic -> CyclingMeasurements.heartRate(bytes)?.let {
                samples["heart"] = Reading(it, t); record("heart", it)
            }
            Metric.POWER.characteristic -> CyclingMeasurements.power(bytes)?.let { power ->
                samples["power"] = Reading(power.watts, t); record("power.$address", maxOf(0, power.watts))
                power.crank?.let { learn("cadence", address); cadence(address, "power", it, t, samples) }
            }
            Metric.CADENCE.characteristic -> CyclingMeasurements.cadenceEvent(bytes)?.let {
                cadence(address, "cadence", it, t, samples)
            }
        }
    }

    private fun cadence(address: String, source: String, event: CyclingMeasurements.CrankEvent, t: Long, samples: MutableMap<String, Reading>) {
        val key = "$address|$source"
        val readingKey = "cadence.$source"
        val previous = cranks[key]
        if (previous != null) {
            val gap = t - previous.changedAt
            if (previous.event == event) {
                if (gap >= 3000) { samples[readingKey] = Reading(0, t); record(readingKey, 0) }
                return
            }
            val rpm = if (gap < 8000) event.cadenceSince(previous.event) else null
            if (rpm != null) { samples[readingKey] = Reading(rpm, t); record(readingKey, rpm) } else samples.remove(readingKey)
        }
        cranks[key] = CrankState(event, t)
    }

    private fun record(key: String, value: Int) = windows.getOrPut(key) { AverageWindow() }.add(value)

    /** Última lectura reciente (8 s) de cada métrica. */
    fun telemetry(at: Long = now()): Telemetry {
        fun latest(key: String) = readings.values.mapNotNull { it[key] }.filter { at - it.at < 8000 }.maxByOrNull { it.at }?.value
        val heart = latest("heart") ?: watchHeart?.takeIf { at - it.at < 8000 }?.value
        val power = PedalPower.total(powerSensors().map { freshPower(it, at) }) ?: latest("power")
        return Telemetry(heart, latest("cadence.cadence") ?: latest("cadence.power"), power)
    }

    /** Potenciómetros vinculados (dos si son pedales dobles). */
    fun powerSensors(): List<String> = selected.filter { "power" in kinds(it) }.sorted()

    fun pedalSide(address: String): PedalPower.Side? = names[address]?.let(PedalPower::side)

    private fun freshPower(address: String, at: Long): Int? =
        readings[address]?.get("power")?.takeIf { at - it.at in 0..8000 }?.value?.let { maxOf(0, it) }

    /** % de la pierna izquierda con dos pedales identificados. */
    fun pedalBalance(at: Long = now()): Int? {
        val pedals = powerSensors()
        if (pedals.size != 2) return null
        val left = pedals.firstOrNull { pedalSide(it) == PedalPower.Side.LEFT } ?: return null
        val right = pedals.firstOrNull { pedalSide(it) == PedalPower.Side.RIGHT } ?: return null
        return PedalPower.leftBalance(freshPower(left, at), freshPower(right, at))
    }

    fun livePedals(at: Long = now()): Int = powerSensors().count { freshPower(it, at) != null }

    /** Medias desde el informe anterior (como en iPhone); vacía las medias. */
    fun reportTelemetry(at: Long = now()): Telemetry {
        val latest = telemetry(at)
        val heart = windows["heart"]?.take()
        val watch = windows["heart.watch"]?.take()
        // Cada potenciómetro por separado: con dos pedales se suman.
        val pedalValues = powerSensors().map { windows["power.$it"]?.take() ?: freshPower(it, at) }
        windows.keys.filter { it.startsWith("power.") }.forEach { windows[it]?.take() }
        val power = PedalPower.total(pedalValues)
        val sensorCadence = windows["cadence.cadence"]?.take()
        val powerCadence = windows["cadence.power"]?.take()
        return Telemetry(heart ?: watch ?: latest.heartRate, sensorCadence ?: powerCadence ?: latest.cadence, power ?: latest.power)
    }

    fun startWatchHeartRate() {
        if (!granted(Manifest.permission.BODY_SENSORS)) return
        sensorManager?.getDefaultSensor(Sensor.TYPE_HEART_RATE)?.let {
            sensorManager?.registerListener(watchListener, it, SensorManager.SENSOR_DELAY_NORMAL)
        }
    }

    fun stopWatchHeartRate() {
        sensorManager?.unregisterListener(watchListener)
        watchHeart = null
    }

    val hasWatchHeartRate get() = sensorManager?.getDefaultSensor(Sensor.TYPE_HEART_RATE) != null

    /** Informe para Track4Race (mismo formato que la app de iPhone). */
    fun remoteReport(at: Long = now()): JSONObject {
        fun entry(address: String) = JSONObject().apply {
            put("id", address)
            put("name", names[address] ?: "Sensor Bluetooth")
            put("kinds", JSONArray(kinds(address).sorted()))
            put("connected", address in connected)
            discovered[address]?.let { put("rssi", it.rssi) }
        }
        val recent = discovered.filter { at - it.value.seenAt < 120_000 && it.key !in selected }
            .entries.sortedByDescending { it.value.rssi }.take(30).map { it.key }
        val values = telemetry(at)
        return JSONObject().apply {
            put("bluetooth", bluetoothState)
            put("scanning", isScanning)
            put("discovered", JSONArray(recent.map(::entry)))
            put("paired", JSONArray(selected.sorted().map(::entry)))
            put("telemetry", JSONObject().apply {
                values.heartRate?.let { put("heartRate", it) }
                values.cadence?.let { put("cadence", it) }
                values.power?.let { put("power", it) }
            })
        }
    }

    companion object {
        val CCCD: UUID = uuid16("2902")
        fun uuid16(short: String): UUID = UUID.fromString("0000$short-0000-1000-8000-00805f9b34fb")
        fun now() = System.currentTimeMillis()
    }
}
