// SPDX-License-Identifier: GPL-3.0-or-later
package de.sgitaize.openminipump

import android.app.Application
import android.app.LocaleManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.content.res.Resources
import android.os.Build
import android.os.Handler
import android.os.Looper

class OpenMinipumpApp : Application() {
    val model: AppModel by lazy { AppModel(this) }

    override fun onCreate() {
        super.onCreate()
        instance = this
        followLanguage()
    }

    private var localized: Resources? = null

    /** All texts outside of the screens (notifications, protocol texts) come from here. */
    override fun getResources(): Resources = localized ?: super.getResources()

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        followLanguage()
    }

    /**
     * Android gives a new app language to the activity, but not to an application that is only
     * running in the background, which is the normal case here. Without this, screens and
     * notifications would mix two languages until the next restart.
     */
    fun followLanguage() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        val manager = getSystemService(LocaleManager::class.java) ?: return
        val wanted = manager.applicationLocales.takeUnless { it.isEmpty } ?: manager.systemLocales
        val current = super.getResources().configuration
        localized = if (wanted.isEmpty || wanted[0] == current.locales[0]) null
        else createConfigurationContext(Configuration(current).apply { setLocales(wanted) }).resources
    }

    companion object {
        lateinit var instance: OpenMinipumpApp
            private set

        val main = Handler(Looper.getMainLooper())

        fun model(context: Context): AppModel = (context.applicationContext as OpenMinipumpApp).model

        fun string(id: Int, vararg args: Any): String = instance.getString(id, *args)
    }
}

/** Restarts the service after a reboot or an app update, so the pump can reconnect. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED && intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        val model = OpenMinipumpApp.model(context)
        if (model.termsAccepted && AppModel.hasBluetoothPermissions(context)) PumpService.start(context)
    }
}
