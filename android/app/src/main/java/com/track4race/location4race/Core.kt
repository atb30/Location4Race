package com.track4race.location4race

import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale
import java.util.UUID

// Lógica sin Android (se prueba en el ordenador). Es la misma que la de la app
// de iPhone: identificador, medias por intervalo, lectura de sensores
// Bluetooth y formato de envío a Traccar.

object DeviceIdentifier {
    fun make(uuid: UUID = UUID.randomUUID()): String =
        "L4R-" + uuid.toString().replace("-", "").uppercase(Locale.ROOT)

    fun isValid(value: String): Boolean = Regex("^L4R-[0-9A-F]{32}$").matches(value)
}

object MotionPolicy {
    /** m/s, con histéresis para no cambiar de estado en cada semáforo. */
    fun isMoving(speed: Double, wasMoving: Boolean): Boolean = speed >= if (wasMoving) 0.4 else 0.8

    /** Segundos entre informes: 2 en marcha, 10 parado. */
    fun intervalSeconds(isMoving: Boolean): Long = if (isMoving) 2 else 10
}

/** Media de las lecturas de un sensor entre dos informes. */
class AverageWindow {
    private var sum = 0.0
    private var count = 0

    fun add(value: Int) {
        sum += value
        count += 1
    }

    /** Media redondeada desde la última llamada (y empieza de nuevo); null si no llegó nada. */
    fun take(): Int? {
        val result = if (count > 0) Math.round(sum / count).toInt() else null
        sum = 0.0
        count = 0
        return result
    }
}

object CyclingMeasurements {
    data class CrankEvent(val revolutions: Int, val ticks: Int) {
        /** rpm desde el evento anterior (contadores de 16 bits que dan la vuelta). */
        fun cadenceSince(previous: CrankEvent): Int? {
            val elapsed = (ticks - previous.ticks) and 0xFFFF
            if (elapsed <= 0) return null
            val revs = (revolutions - previous.revolutions) and 0xFFFF
            val rpm = revs * 61440.0 / elapsed
            return if (rpm <= 250) Math.round(rpm).toInt() else null
        }
    }

    data class Power(val watts: Int, val crank: CrankEvent?)

    fun heartRate(bytes: ByteArray): Int? {
        if (bytes.size < 2) return null
        val flags = u8(bytes, 0)
        if (flags and 0x06 == 0x04) return null // Sin contacto con la piel.
        return if (flags and 1 == 0) u8(bytes, 1) else word(bytes, 1)
    }

    fun cadenceEvent(bytes: ByteArray): CrankEvent? {
        if (bytes.isEmpty()) return null
        val flags = u8(bytes, 0)
        if (flags and 2 == 0) return null
        return crank(bytes, if (flags and 1 == 0) 1 else 7)
    }

    fun power(bytes: ByteArray): Power? {
        val flags = word(bytes, 0) ?: return null
        val raw = word(bytes, 2) ?: return null
        var offset = 4
        if (flags and 0x01 != 0) offset += 1 // Balance de pedales
        if (flags and 0x04 != 0) offset += 2 // Par acumulado
        if (flags and 0x10 != 0) offset += 6 // Datos de rueda
        val watts = raw.toShort().toInt()
        return Power(watts, if (flags and 0x20 == 0) null else crank(bytes, offset))
    }

    private fun crank(bytes: ByteArray, offset: Int): CrankEvent? {
        val revolutions = word(bytes, offset) ?: return null
        val ticks = word(bytes, offset + 2) ?: return null
        return CrankEvent(revolutions, ticks)
    }

    private fun u8(bytes: ByteArray, i: Int) = bytes[i].toInt() and 0xFF

    private fun word(bytes: ByteArray, offset: Int): Int? =
        if (bytes.size < offset + 2) null else u8(bytes, offset) or (u8(bytes, offset + 1) shl 8)
}

data class Telemetry(val heartRate: Int? = null, val cadence: Int? = null, val power: Int? = null)

/** Una posición con las medias de los sensores desde la anterior. */
data class Report(
    val latitude: Double,
    val longitude: Double,
    val timeMillis: Long,
    val altitude: Double,
    val accuracy: Double,
    /** m/s, negativo si no se sabe. */
    val speed: Double,
    /** Grados, negativo si no se sabe. */
    val bearing: Double,
    val telemetry: Telemetry,
    /** Inicio de la actividad (segundos Unix); Track4Race agrupa con esto. */
    val session: Long,
) {
    /** Parámetros del protocolo OsmAnd de Traccar (igual que en iPhone). */
    fun queryParameters(deviceId: String): List<Pair<String, String>> {
        val p = mutableListOf(
            "id" to deviceId,
            "lat" to String.format(Locale.ROOT, "%.7f", latitude),
            "lon" to String.format(Locale.ROOT, "%.7f", longitude),
            "timestamp" to timeMillis.toString(),
            "altitude" to String.format(Locale.ROOT, "%.1f", altitude),
            "accuracy" to String.format(Locale.ROOT, "%.1f", accuracy),
        )
        if (speed >= 0) p += "speed" to String.format(Locale.ROOT, "%.2f", speed * 1.9438445) // nudos
        if (bearing >= 0) p += "bearing" to String.format(Locale.ROOT, "%.1f", bearing)
        if (session > 0) p += "session" to session.toString()
        telemetry.heartRate?.let { p += "heartRate" to it.toString() }
        telemetry.cadence?.let { p += "cadence" to it.toString() }
        telemetry.power?.let { p += "power" to it.toString() }
        return p
    }

    /** Punto para el envío por lotes a Track4Race (velocidad en nudos, como OsmAnd). */
    fun batchJson(): JSONObject = JSONObject().apply {
        put("t", timeMillis); put("lat", latitude); put("lon", longitude)
        put("alt", altitude); put("acc", accuracy); put("ses", session)
        if (speed >= 0) put("spd", speed * 1.9438445)
        if (bearing >= 0) put("brg", bearing)
        telemetry.heartRate?.let { put("hr", it) }
        telemetry.cadence?.let { put("cad", it) }
        telemetry.power?.let { put("pw", it) }
    }

    fun toJson(): JSONObject = JSONObject().apply {
        put("lat", latitude); put("lon", longitude); put("t", timeMillis)
        put("alt", altitude); put("acc", accuracy); put("spd", speed); put("brg", bearing)
        put("ses", session)
        telemetry.heartRate?.let { put("hr", it) }
        telemetry.cadence?.let { put("cad", it) }
        telemetry.power?.let { put("pw", it) }
    }

    companion object {
        fun fromJson(o: JSONObject) = Report(
            o.getDouble("lat"), o.getDouble("lon"), o.getLong("t"),
            o.optDouble("alt", 0.0), o.optDouble("acc", 0.0), o.optDouble("spd", -1.0), o.optDouble("brg", -1.0),
            Telemetry(
                if (o.has("hr")) o.getInt("hr") else null,
                if (o.has("cad")) o.getInt("cad") else null,
                if (o.has("pw")) o.getInt("pw") else null,
            ),
            o.optLong("ses", 0),
        )
    }
}

/**
 * Cola sin cobertura: unas 4 horas a 2 s. Se envía primero lo más reciente
 * (para el directo) y luego lo atrasado. Si se llena, se descarta lo más viejo.
 */
class ReportQueue(private val capacity: Int = 7200, initial: List<Report> = emptyList()) {
    private val items = ArrayDeque(initial.takeLast(capacity))

    val size get() = items.size
    fun isEmpty() = items.isEmpty()
    fun elements(): List<Report> = items.toList()

    fun push(report: Report) {
        items.addLast(report)
        while (items.size > capacity) items.removeFirst()
    }

    fun popNewest(): Report? = items.removeLastOrNull()

    fun newest(): Report? = items.lastOrNull()
    fun oldest(): Report? = items.firstOrNull()

    /** Saca hasta `limit` de los más nuevos (el más nuevo primero), para enviarlos juntos. */
    fun popNewest(limit: Int): List<Report> {
        val chunk = mutableListOf<Report>()
        while (chunk.size < limit) chunk += items.removeLastOrNull() ?: break
        return chunk
    }

    /** Devuelve a la cola uno que no se pudo enviar, en su sitio por hora. */
    fun restore(report: Report) {
        val index = items.indexOfFirst { it.timeMillis > report.timeMillis }
        if (index < 0) items.addLast(report) else items.add(index, report)
        while (items.size > capacity) items.removeFirst()
    }

    fun clear() = items.clear()

    fun toJson(): String = JSONArray().apply { items.forEach { put(it.toJson()) } }.toString()

    companion object {
        fun parse(json: String?): List<Report> {
            if (json.isNullOrBlank()) return emptyList()
            return try {
                val array = JSONArray(json)
                (0 until array.length()).map { Report.fromJson(array.getJSONObject(it)) }
            } catch (_: Exception) {
                emptyList()
            }
        }
    }
}

/**
 * Potenciómetros de doble pedal (Favero Assioma Duo en «Dual channel», P1…):
 * cada pedal manda solo su pierna. Con dos vinculados se suman; si uno deja
 * de dar datos, el otro cuenta doble. Igual que PedalPower.swift en iOS.
 */
object PedalPower {
    enum class Side { LEFT, RIGHT }

    fun side(name: String): Side? {
        val t = name.trim().uppercase()
        if (t.length < 2) return null
        val before = t[t.length - 2]
        if (!(before.isDigit() || before in " -_")) return null
        return when (t.last()) { 'L' -> Side.LEFT; 'R' -> Side.RIGHT; else -> null }
    }

    fun family(name: String): String = name.uppercase().takeWhile { it.isLetter() }

    fun partnerIndex(name: String, candidates: List<String>): Int? {
        val side = side(name) ?: return null
        val family = family(name).ifEmpty { return null }
        return candidates.indexOfFirst { other ->
            val s = side(other)
            s != null && s != side && family(other) == family
        }.takeIf { it >= 0 }
    }

    fun total(values: List<Int?>): Int? {
        val present = values.filterNotNull()
        if (present.isEmpty()) return null
        if (values.size == 2 && present.size == 1) return present[0] * 2
        if (values.size <= 1) return present[0]
        return present.sum()
    }

    fun leftBalance(left: Int?, right: Int?): Int? {
        if (left == null || right == null || left < 0 || right < 0 || left + right == 0) return null
        return Math.round(left * 100.0 / (left + right)).toInt()
    }
}
