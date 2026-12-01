package com.follow.clashx.service

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.PowerManager
import androidx.core.content.getSystemService
import com.follow.clashx.common.GlobalState
import com.follow.clashx.common.registerReceiverCompat
import com.follow.clashx.core.Core

internal enum class CorePowerMode(val value: Int) {
    Active(0),
    ScreenOff(1),
    Idle(2),
}

internal fun corePowerMode(interactive: Boolean, idle: Boolean): CorePowerMode = when {
    idle -> CorePowerMode.Idle
    interactive -> CorePowerMode.Active
    else -> CorePowerMode.ScreenOff
}

// The Core can run provider checks in this process even before a VPN service starts.
object PowerObserver {
    private var registered = false
    private var currentMode: CorePowerMode? = null

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = update(context)
    }

    @Synchronized
    fun start() {
        val application = GlobalState.application
        if (!registered) {
            registered = runCatching {
                application.registerReceiverCompat(receiver, IntentFilter().apply {
                    addAction(Intent.ACTION_SCREEN_ON)
                    addAction(Intent.ACTION_SCREEN_OFF)
                    addAction(PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED)
                })
            }.onFailure { error -> GlobalState.log("Unable to observe power state: $error") }
                .isSuccess
        }
        update(application)
    }

    @Synchronized
    private fun update(context: Context) {
        val power = context.getSystemService<PowerManager>() ?: return
        val mode = corePowerMode(power.isInteractive, power.isDeviceIdleMode)
        if (mode == currentMode) return
        if (Core.setPowersave(mode.value)) {
            currentMode = mode
            GlobalState.log("Core power mode: $mode")
        }
    }
}
