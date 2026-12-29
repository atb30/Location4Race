package com.track4race.location4race

import android.app.Activity
import android.app.admin.DeviceAdminReceiver
import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.UserManager

/** Receptor de administrador: lo pide Android para que la app sea «dueña» del reloj. */
class KioskAdmin : DeviceAdminReceiver()

/**
 * Modo «reloj del equipo»: Location4Race es la única app del reloj.
 *
 * Se activa UNA vez por reloj, por cable, haciendo a la app propietaria del
 * dispositivo (`adb shell dpm set-device-owner com.track4race.location4race/.KioskAdmin`).
 * Desde entonces:
 *  - es la pantalla de inicio (al encender sale ella; el botón de inicio vuelve a ella);
 *  - queda fijada (modo quiosco): no se puede salir a otras apps ni a Ajustes;
 *  - sin barra de notificaciones ni bloqueo de pantalla;
 *  - el menú de apagado sigue funcionando.
 * Se sale con la pantalla escondida (título 3 s) y el código del equipo.
 */
object Kiosk {
    const val EXIT_PIN = "2027"

    private fun dpm(ctx: Context) = ctx.getSystemService(Context.DEVICE_POLICY_SERVICE) as DevicePolicyManager
    private fun admin(ctx: Context) = ComponentName(ctx, KioskAdmin::class.java)
    private fun prefs(ctx: Context) = ctx.getSharedPreferences("kiosk", Context.MODE_PRIVATE)

    fun isOwner(ctx: Context) = dpm(ctx).isDeviceOwnerApp(ctx.packageName)

    /** Quiosco apagado a mano por el staff (hasta que se vuelva a encender). */
    fun isPaused(ctx: Context) = prefs(ctx).getBoolean("paused", false)

    fun isActive(ctx: Context) = isOwner(ctx) && !isPaused(ctx)

    /**
     * Sin cable (la app no es la dueña del reloj): «fijar pantalla» de Android.
     * Android pregunta una vez «¿Fijar la app?» y luego no deja salir de ella;
     * solo se sale desde la pantalla escondida con el código.
     */
    fun isPinned(ctx: Context) = !isOwner(ctx) && prefs(ctx).getBoolean("pinned", false)

    fun pin(activity: Activity) {
        prefs(activity).edit().putBoolean("pinned", true).apply()
        lockIfNeeded(activity)
    }

    /** Solo fija si no lo está ya: así Android no repite el cartel de «pantalla fijada» cada vez que se enciende la pantalla. */
    private fun lockIfNeeded(activity: Activity) {
        val am = activity.getSystemService(Context.ACTIVITY_SERVICE) as android.app.ActivityManager
        if (am.lockTaskModeState != android.app.ActivityManager.LOCK_TASK_MODE_NONE) return
        runCatching { activity.startLockTask() }
    }

    fun unpin(activity: Activity) {
        prefs(activity).edit().putBoolean("pinned", false).apply()
        runCatching { activity.stopLockTask() }
    }

    /** Aplica las restricciones y fija la app. Llamar en onResume. */
    fun apply(activity: Activity) {
        if (isPinned(activity)) { lockIfNeeded(activity); return }
        if (!isActive(activity)) return
        val dpm = dpm(activity)
        val admin = admin(activity)
        runCatching { dpm.setLockTaskPackages(admin, arrayOf(activity.packageName)) }
        if (Build.VERSION.SDK_INT >= 28) {
            // Solo el menú de apagado (para poder apagar el reloj).
            runCatching { dpm.setLockTaskFeatures(admin, DevicePolicyManager.LOCK_TASK_FEATURE_GLOBAL_ACTIONS) }
        }
        runCatching {
            val home = IntentFilter(Intent.ACTION_MAIN).apply {
                addCategory(Intent.CATEGORY_HOME)
                addCategory(Intent.CATEGORY_DEFAULT)
            }
            dpm.addPersistentPreferredActivity(admin, home, ComponentName(activity, MainActivity::class.java))
        }
        // Fuera botones flotantes y menús de accesibilidad de otras apps (bola flotante, etc.).
        runCatching { dpm.setPermittedAccessibilityServices(admin, listOf(activity.packageName)) }
        runCatching { dpm.setPermittedInputMethods(admin, null) }
        runCatching { dpm.setStatusBarDisabled(admin, true) }
        runCatching { dpm.setKeyguardDisabled(admin, true) }
        for (r in listOf(UserManager.DISALLOW_SAFE_BOOT, UserManager.DISALLOW_ADD_USER, UserManager.DISALLOW_FACTORY_RESET)) {
            runCatching { dpm.addUserRestriction(admin, r) }
        }
        lockIfNeeded(activity)
    }

    /** Sale del quiosco (staff, con código). Se vuelve a activar con [resume]. */
    fun pause(activity: Activity) {
        prefs(activity).edit().putBoolean("paused", true).apply()
        if (!isOwner(activity)) return
        val dpm = dpm(activity)
        val admin = admin(activity)
        runCatching { activity.stopLockTask() }
        runCatching { dpm.clearPackagePersistentPreferredActivities(admin, activity.packageName) }
        runCatching { dpm.setPermittedAccessibilityServices(admin, null) }
        runCatching { dpm.setStatusBarDisabled(admin, false) }
        runCatching { dpm.setKeyguardDisabled(admin, false) }
        runCatching { dpm.clearUserRestriction(admin, UserManager.DISALLOW_FACTORY_RESET) }
    }

    fun resume(activity: Activity) {
        prefs(activity).edit().putBoolean("paused", false).apply()
        apply(activity)
    }

    /** Deja de ser propietaria del reloj (para devolverlo a normal sin borrarlo). */
    fun release(activity: Activity) {
        pause(activity)
        if (isOwner(activity)) runCatching { dpm(activity).clearDeviceOwnerApp(activity.packageName) }
        prefs(activity).edit().putBoolean("paused", false).apply()
    }
}
