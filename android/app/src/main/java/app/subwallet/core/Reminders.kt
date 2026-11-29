package app.subwallet.core

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import app.subwallet.MainActivity
import app.subwallet.SubWalletApp
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import java.util.concurrent.TimeUnit

/** One notification per active subscription before its next renewal (WorkManager survives reboots). */
object Reminders {
    private const val CHANNEL = "renewals"
    private const val TAG = "renewal"

    fun title(name: String, daysBefore: Int): String = when {
        daysBefore < 1 -> t("$name renews today", "$name 今天续费")
        daysBefore == 1 -> t("$name renews tomorrow", "$name 明天续费")
        else -> t("$name renews in $daysBefore days", "$name $daysBefore 天后续费")
    }

    fun body(amount: String, date: LocalDate): String =
        t("$amount will be charged on ${Fmt.short(date)}.", "${Fmt.short(date)}将扣费 $amount。")

    fun fireTime(renewal: LocalDate, days: Int, minutes: Int): LocalDateTime =
        renewal.minusDays(maxOf(0, days).toLong()).atStartOfDay().plusMinutes(minutes.toLong())

    fun hasPermission(context: Context): Boolean =
        Build.VERSION.SDK_INT < 33 ||
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

    fun ensureChannel(context: Context) {
        val nm = context.getSystemService(NotificationManager::class.java)
        if (nm.getNotificationChannel(CHANNEL) == null) {
            nm.createNotificationChannel(NotificationChannel(CHANNEL, t("Renewals", "续费提醒"), NotificationManager.IMPORTANCE_DEFAULT))
        }
    }

    /** Replaces every pending renewal reminder with a fresh set. */
    fun reschedule(context: Context, subs: List<Sub>, prefs: Prefs) {
        val wm = WorkManager.getInstance(context)
        wm.cancelAllWorkByTag(TAG)
        if (!prefs.notificationsOn.value) return
        val minutes = prefs.remindMinutes.value
        val now = LocalDateTime.now()
        for (s in subs) {
            if (s.isArchived || s.remindDays < 0) continue
            var renewal = Billing.next(s.anchor, s.cycle)
            var fire = fireTime(renewal, s.remindDays, minutes)
            if (!fire.isAfter(now)) {
                renewal = Billing.next(s.anchor, s.cycle, renewal.plusDays(1))
                fire = fireTime(renewal, s.remindDays, minutes)
            }
            val delay = java.time.Duration.between(now.atZone(ZoneId.systemDefault()), fire.atZone(ZoneId.systemDefault())).toMillis()
            val req = OneTimeWorkRequestBuilder<ReminderWorker>()
                .setInitialDelay(delay, TimeUnit.MILLISECONDS)
                .addTag(TAG)
                .setInputData(workDataOf(
                    "id" to s.id,
                    "title" to title(s.name, s.remindDays),
                    "body" to body(Fmt.money(s.price, s.currency), renewal),
                ))
                .build()
            wm.enqueueUniqueWork("$TAG.${s.id}", ExistingWorkPolicy.REPLACE, req)
        }
    }

    fun post(context: Context, id: String, title: String, body: String) {
        if (!hasPermission(context)) return
        ensureChannel(context)
        val open = PendingIntent.getActivity(context, 0, Intent(context, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val n = NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(app.subwallet.R.drawable.ic_notification)
            .setContentTitle(title)
            .setContentText(body)
            .setContentIntent(open)
            .setAutoCancel(true)
            .build()
        try {
            NotificationManagerCompat.from(context).notify(id.hashCode(), n)
        } catch (_: SecurityException) {
        }
    }
}

class ReminderWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        val id = inputData.getString("id") ?: return Result.success()
        Reminders.post(applicationContext, id, inputData.getString("title").orEmpty(), inputData.getString("body").orEmpty())
        // line up the next renewal's reminder even if the app isn't opened
        val app = applicationContext as SubWalletApp
        Reminders.reschedule(applicationContext, app.store.subs.value, app.prefs)
        return Result.success()
    }
}
