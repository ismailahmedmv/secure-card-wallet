package com.picad.securecardwallet

import android.Manifest
import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import androidx.core.app.NotificationChannelCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId

/**
 * Shows a notification on the days it was given, also when the app is closed. Only the days are kept here, never which card they are for,
 * because this has to work while the vault is locked.
 */
object Reminders {
    private const val DAYS = "expiry.days"
    private const val SHOWN = "expiry.shown"
    private const val CHANNEL = "expiry"
    private const val HOUR = 10
    private fun prefs(ctx: Context) = ctx.getSharedPreferences("scw", Context.MODE_PRIVATE)
    private fun days(ctx: Context) = prefs(ctx).getString(DAYS, "")!!.split(',').mapNotNull { runCatching { LocalDate.parse(it) }.getOrNull() }

    fun set(ctx: Context, days: List<LocalDate>) {
        prefs(ctx).edit().putString(DAYS, days.joinToString(",")).apply()
        schedule(ctx, days)
    }

    /** One alarm for the next day. The phone may be off or asleep then, so [check] also runs when it starts. */
    private fun schedule(ctx: Context, days: List<LocalDate>) {
        val alarms = ctx.getSystemService(AlarmManager::class.java)
        val intent = PendingIntent.getBroadcast(ctx, 0, Intent(ctx, ReminderReceiver::class.java), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val next = days.map { it.atTime(HOUR, 0) }.filter { it > LocalDateTime.now() }.minOrNull()
        if (next == null) alarms.cancel(intent)
        else alarms.set(AlarmManager.RTC, next.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli(), intent)
    }

    fun check(ctx: Context, now: LocalDateTime = LocalDateTime.now()) {
        val days = days(ctx); val shown = prefs(ctx).getString(SHOWN, "")!!
        val due = due(days, shown, now)
        if (due != null) { prefs(ctx).edit().putString(SHOWN, due.toString()).apply(); show(ctx) }
        schedule(ctx, days)
    }
    /** The day to show now: it has come, its month isn't over, and it wasn't shown before. */
    fun due(days: List<LocalDate>, shown: String, now: LocalDateTime): LocalDate? =
        days.filter { it.atTime(HOUR, 0) <= now && it.withDayOfMonth(1) == now.toLocalDate().withDayOfMonth(1) && it.toString() > shown }.maxOrNull()

    private fun show(ctx: Context) {
        if (!allowed(ctx)) return
        val all = NotificationManagerCompat.from(ctx)
        all.createNotificationChannel(NotificationChannelCompat.Builder(CHANNEL, NotificationManagerCompat.IMPORTANCE_DEFAULT).setName("Card expiry").build())
        val open = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName)?.let { PendingIntent.getActivity(ctx, 1, it, PendingIntent.FLAG_IMMUTABLE) }
        val n = NotificationCompat.Builder(ctx, CHANNEL).setSmallIcon(R.drawable.ic_notify).setContentTitle(ExpiryReminders.TITLE).setContentText(ExpiryReminders.TEXT)
            .setStyle(NotificationCompat.BigTextStyle().bigText(ExpiryReminders.TEXT)).setContentIntent(open).setAutoCancel(true).setVisibility(NotificationCompat.VISIBILITY_PUBLIC).build()
        try { all.notify(1, n) } catch (_: SecurityException) { }   // permission was taken back
    }

    fun mustAsk(ctx: Context) = android.os.Build.VERSION.SDK_INT >= 33 && ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
    fun allowed(ctx: Context) = !mustAsk(ctx) && NotificationManagerCompat.from(ctx).areNotificationsEnabled()
}

class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = Reminders.check(context)
}
