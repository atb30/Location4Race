package com.track4race.location4race

import android.accessibilityservice.AccessibilityService
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.service.quicksettings.TileService
import android.view.accessibility.AccessibilityEvent

/**
 * Servicio de accesibilidad de Location4Race, solo para abrir el menú de
 * apagar de Android (una app no puede apagar el reloj por sí misma).
 * Se activa una vez en Ajustes → Accesibilidad → «Location4Race · Apagar».
 */
class PowerMenuService : AccessibilityService() {
    override fun onServiceConnected() { instance = this }
    override fun onUnbind(intent: Intent?): Boolean { instance = null; return super.onUnbind(intent) }
    override fun onAccessibilityEvent(event: AccessibilityEvent?) {}
    override fun onInterrupt() {}

    companion object {
        @Volatile private var instance: PowerMenuService? = null

        /** Abre el menú de apagar; false si el servicio no está activado. */
        fun open(): Boolean {
            val service = instance ?: return false
            Handler(Looper.getMainLooper()).postDelayed({
                service.performGlobalAction(GLOBAL_ACTION_POWER_DIALOG)
            }, 400)
            return true
        }
    }
}

/** Botón «Apagar reloj» en el panel que se despliega desde arriba. */
class PowerTileService : TileService() {
    override fun onClick() {
        val intent = Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .putExtra(MainActivity.EXTRA_POWER, true)
        // Cierra el panel y abre la app, que muestra el menú de apagar.
        startActivityAndCollapse(intent)
    }
}
