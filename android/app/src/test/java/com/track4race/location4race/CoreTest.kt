package com.track4race.location4race

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CoreTest {
    private fun bytes(vararg values: Int) = ByteArray(values.size) { values[it].toByte() }

    @Test fun identifier() {
        val id = DeviceIdentifier.make()
        assertTrue(DeviceIdentifier.isValid(id))
        assertFalse(DeviceIdentifier.isValid("L4R-123"))
    }

    @Test fun averages() {
        val window = AverageWindow()
        assertNull(window.take())
        listOf(200, 260, 0, 301).forEach(window::add)
        assertEquals(190, window.take())
        assertNull(window.take())
    }

    @Test fun heartRate() {
        assertEquals(72, CyclingMeasurements.heartRate(bytes(0x00, 72)))
        assertEquals(300, CyclingMeasurements.heartRate(bytes(0x01, 0x2C, 0x01)))
        assertNull(CyclingMeasurements.heartRate(bytes(0x04, 72))) // sin contacto
    }

    @Test fun powerWithCrank() {
        // flags 0x20 (crank), 250 W, 10 revoluciones, 1024 ticks
        val power = CyclingMeasurements.power(bytes(0x20, 0x00, 0xFA, 0x00, 10, 0, 0x00, 0x04))!!
        assertEquals(250, power.watts)
        val next = CyclingMeasurements.CrankEvent(11, 1024 + 683) // 1 vuelta en ~0,67 s
        assertEquals(90, next.cadenceSince(power.crank!!))
    }

    @Test fun cadenceWraps() {
        val a = CyclingMeasurements.CrankEvent(65535, 65000)
        val b = CyclingMeasurements.CrankEvent(0, 65000 + 682 - 65536)
        assertEquals(90, b.cadenceSince(a))
    }

    @Test fun reportParameters() {
        val report = Report(40.9, -5.66, 1_700_000_000_000, 800.0, 4.0, 10.0, 90.0, Telemetry(150, 88, 240), 1_699_999_000)
        val params = report.queryParameters("L4R-X").toMap()
        assertEquals("40.9000000", params["lat"])
        assertEquals("19.44", params["speed"])
        assertEquals("1699999000", params["session"])
        assertEquals("240", params["power"])
    }

    @Test fun queueNewestFirstAndRestore() {
        fun r(t: Long) = Report(0.0, 0.0, t, 0.0, 0.0, -1.0, -1.0, Telemetry(), 1)
        val queue = ReportQueue(3)
        listOf(1L, 2, 3, 4).forEach { queue.push(r(it)) }
        assertEquals(3, queue.size)
        val newest = queue.popNewest()!!
        assertEquals(4, newest.timeMillis)
        queue.restore(newest)
        assertEquals(listOf(2L, 3, 4), queue.elements().map { it.timeMillis })
        val again = ReportQueue(10, ReportQueue.parse(queue.toJson()))
        assertEquals(3, again.size)
    }

    @Test fun queueChunkAndBatchJson() {
        val queue = ReportQueue(10)
        (1..5).forEach { queue.push(Report(40.0, -5.0, it * 1000L, 800.0, 5.0, 10.0, -1.0, Telemetry(power = 200), 1)) }
        assertEquals(5000L, queue.newest()?.timeMillis)
        assertEquals(1000L, queue.oldest()?.timeMillis)
        assertEquals(listOf(5000L, 4000L, 3000L), queue.popNewest(3).map { it.timeMillis })
        assertEquals(2, queue.size)
        val json = queue.newest()!!.batchJson()
        assertEquals("19.44", String.format(java.util.Locale.ROOT, "%.2f", json.getDouble("spd")))
        assertEquals(false, json.has("brg"))
        assertEquals(200, json.getInt("pw"))
    }
}
