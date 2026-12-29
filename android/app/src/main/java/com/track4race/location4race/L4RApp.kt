package com.track4race.location4race

import android.app.Application
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper

/** Estado compartido entre la pantalla y el servicio de seguimiento. */
class L4RApp : Application() {
    lateinit var sensors: SensorHub
        private set
    lateinit var tracker: Tracker
        private set
    lateinit var remote: RemoteControl
        private set
    lateinit var inbox: StaffInbox
        private set
    lateinit var alert: RiderAlert
        private set

    private val main = Handler(Looper.getMainLooper())
    private var ticks = 0

    private val ticker = object : Runnable {
        override fun run() {
            remote.tick()
            inbox.tick()
            if (++ticks % 3 == 0) tracker.flushPending()
            main.postDelayed(this, 1000)
        }
    }

    override fun onCreate() {
        super.onCreate()
        instance = this
        sensors = SensorHub(this)
        tracker = Tracker(this, sensors)
        remote = RemoteControl(sensors, tracker)
        inbox = StaffInbox(this, tracker)
        alert = RiderAlert(this).also { it.start() }
        main.postDelayed(ticker, 1000)
        // Si la app se cerró en mitad de una salida, la reanuda.
        if (tracker.wantsTracking && tracker.hasLocationPermission()) startTracking()
    }

    fun startTracking() {
        val intent = Intent(this, TrackingService::class.java)
        runCatching {
            if (Build.VERSION.SDK_INT >= 26) startForegroundService(intent) else startService(intent)
        }
    }

    fun stopTracking() {
        tracker.stop()
        stopService(Intent(this, TrackingService::class.java))
    }

    companion object {
        lateinit var instance: L4RApp
            private set
    }
}
