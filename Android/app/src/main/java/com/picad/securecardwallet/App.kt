package com.picad.securecardwallet

import android.app.Application

/** Starts crash reporting before any activity, so crashes at launch are caught too. */
class App : Application() {
    override fun onCreate() {
        super.onCreate()
        val prefs = getSharedPreferences("scw", MODE_PRIVATE)
        CrashReporting.start(this, prefs)
        RemoteSwitches.init(AndroidPrefs(prefs))
        Thread { RemoteSwitches.refresh() }.start()
    }
}
