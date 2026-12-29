package com.track4race.location4race

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.location.GnssStatus
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper

/** Estado del GPS para la pantalla escondida: satélites vistos/usados, precisión y último punto. */
class GpsProbe(private val context: Context) {
    var inView = 0; private set
    var used = 0; private set
    var bestSnr = 0f; private set
    var last: Location? = null; private set
    var onChange: (() -> Unit)? = null
    private val lm = context.getSystemService(Context.LOCATION_SERVICE) as LocationManager
    private val main = Handler(Looper.getMainLooper())
    private var running = false

    val hasPermission get() = context.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
    val gpsOn get() = runCatching { lm.isProviderEnabled(LocationManager.GPS_PROVIDER) }.getOrDefault(false)

    private val status = object : GnssStatus.Callback() {
        override fun onSatelliteStatusChanged(s: GnssStatus) {
            var u = 0; var best = 0f
            for (i in 0 until s.satelliteCount) { if (s.usedInFix(i)) u++; if (s.getCn0DbHz(i) > best) best = s.getCn0DbHz(i) }
            inView = s.satelliteCount; used = u; bestSnr = best
            main.post { onChange?.invoke() }
        }
    }
    private val listener = object : LocationListener {
        override fun onLocationChanged(l: Location) { last = l; main.post { onChange?.invoke() } }
        override fun onStatusChanged(p: String?, s: Int, e: Bundle?) {}
        override fun onProviderEnabled(p: String) { main.post { onChange?.invoke() } }
        override fun onProviderDisabled(p: String) { main.post { onChange?.invoke() } }
    }

    @SuppressLint("MissingPermission")
    fun start() {
        if (running || !hasPermission) return
        running = true
        runCatching { lm.registerGnssStatusCallback(status, main) }
        runCatching { lm.requestLocationUpdates(LocationManager.GPS_PROVIDER, 1000L, 0f, listener, Looper.getMainLooper()) }
        runCatching { last = lm.getLastKnownLocation(LocationManager.GPS_PROVIDER) }
    }

    /**
     * AGPS: pide a Android descargar por datos la hora exacta y la posición de
     * los satélites. El primer punto llega mucho antes (no todos los relojes lo admiten).
     */
    fun injectAssistance(): Boolean {
        var ok = false
        for (cmd in listOf("force_time_injection", "force_xtra_injection", "force_psds_injection")) {
            if (runCatching { lm.sendExtraCommand(LocationManager.GPS_PROVIDER, cmd, Bundle()) }.getOrDefault(false)) ok = true
        }
        lastInjection = System.currentTimeMillis()
        return ok
    }
    var lastInjection = 0L; private set

    fun stop() {
        if (!running) return
        running = false
        runCatching { lm.unregisterGnssStatusCallback(status) }
        runCatching { lm.removeUpdates(listener) }
    }
}
