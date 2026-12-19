package com.sysarchx.phoshdualboot

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Ao ligar o aparelho, espera a internet e envia os logs para a VPS. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED ||
            intent.action == Intent.ACTION_MY_PACKAGE_REPLACED
        ) {
            LogReporter.uploadOnBoot(context)
        }
    }
}
