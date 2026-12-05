package com.follow.clashx

import android.app.DownloadManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.ParcelFileDescriptor
import android.util.Log
import android.widget.Toast
import androidx.core.app.NotificationCompat
import androidx.core.net.toUri
import com.follow.clashx.service.R as ServiceR
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.security.DigestInputStream
import java.security.MessageDigest
import java.util.UUID
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

internal object UpdateDownload {
    private const val CHANNEL = "app_update"
    private const val NOTIFICATION_ID = 1
    private const val NO_DOWNLOAD = -1L
    private const val LOCAL_DOWNLOAD = -2L
    private val scope = CoroutineScope(Dispatchers.Main.immediate)
    private var installer: ((String) -> Boolean)? = null
    private var preparing = false

    private fun preferences(context: Context) =
        context.getSharedPreferences(CHANNEL, Context.MODE_PRIVATE)

    private fun downloader(context: Context) = context.getSystemService(DownloadManager::class.java)

    private fun notifications(context: Context) =
        context.getSystemService(NotificationManager::class.java)

    private fun pendingId(context: Context) = preferences(context).getLong("id", NO_DOWNLOAD)

    private fun stagedApk(context: Context, id: Long) = File(
        context.filesDir,
        if (id == LOCAL_DOWNLOAD) "updates/fallback-update.apk" else "updates/update-$id.apk",
    )

    fun enqueue(context: Context, url: String, checksum: String?): Long? {
        val uri = url.toUri()
        if ((uri.scheme != "https" && uri.scheme != "http") || uri.host.isNullOrEmpty()) return null
        val prefs = preferences(context)
        val previous = pendingId(context)
        val manager = downloader(context)
        if (previous != NO_DOWNLOAD && prefs.getString("url", null) == url &&
            prefs.getString("sha256", null) == checksum && !prefs.getBoolean("offered", false) &&
            progress(context, previous)?.get("state") in listOf("downloading", "complete")
        ) return previous

        val request = DownloadManager.Request(uri)
            .setTitle(context.getString(R.string.update_downloading))
            .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE)
            .setDestinationInExternalFilesDir(context, "updates", UUID.randomUUID().toString())
        val id = manager.enqueue(request)
        if (!selectDownload(context, id, url, checksum)) {
            manager.remove(id)
            return null
        }
        return id
    }

    fun offerLocalApk(context: Context): Boolean {
        if (!stagedApk(context, LOCAL_DOWNLOAD).isFile ||
            !selectDownload(context, LOCAL_DOWNLOAD, null, null)
        ) return false
        ready(context, LOCAL_DOWNLOAD)
        return true
    }

    private fun selectDownload(context: Context, id: Long, url: String?, checksum: String?): Boolean {
        val prefs = preferences(context)
        val previous = pendingId(context)
        if (!prefs.edit().putLong("id", id).putString("url", url)
                .putString("sha256", checksum).putBoolean("offered", false).commit()
        ) return false

        notifications(context).cancel(CHANNEL, NOTIFICATION_ID)
        if (previous != NO_DOWNLOAD && previous != id) {
            if (previous >= 0) downloader(context).remove(previous)
            stagedApk(context, previous).delete()
        }
        return true
    }

    fun progress(context: Context, id: Long): Map<String, Any>? {
        if (id == pendingId(context) && preferences(context).getBoolean("offered", false) &&
            stagedApk(context, id).isFile
        ) return mapOf("state" to "complete")

        return downloader(context).query(DownloadManager.Query().setFilterById(id))?.use { cursor ->
            if (!cursor.moveToFirst()) return null
            fun value(column: String) = cursor.getLong(cursor.getColumnIndexOrThrow(column))
            mapOf(
                "state" to when (value(DownloadManager.COLUMN_STATUS).toInt()) {
                    DownloadManager.STATUS_SUCCESSFUL -> "complete"
                    DownloadManager.STATUS_FAILED -> "failed"
                    else -> "downloading"
                },
                "received" to value(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR),
                "total" to value(DownloadManager.COLUMN_TOTAL_SIZE_BYTES),
            )
        }
    }

    fun resume(context: Context, install: (String) -> Boolean) {
        installer = install
        ready(context, pendingId(context))
    }

    fun pause() {
        installer = null
    }

    fun ready(context: Context, id: Long) {
        val prefs = preferences(context)
        if (id == NO_DOWNLOAD || id != pendingId(context) || prefs.getBoolean("offered", false) ||
            preparing || (id != LOCAL_DOWNLOAD && progress(context, id)?.get("state") != "complete")
        ) return
        if (installer == null) {
            notifyReady(context)
            return
        }

        preparing = true
        val checksum = prefs.getString("sha256", null)
        scope.launch {
            try {
                val apk = withContext(Dispatchers.IO) { stage(context, id, checksum) }
                if (id != pendingId(context)) {
                    apk?.delete()
                    return@launch
                }
                val install = installer
                if (apk != null && install == null) {
                    notifyReady(context)
                    return@launch
                }
                notifications(context).cancel(CHANNEL, NOTIFICATION_ID)
                if (apk != null && install?.invoke(apk.path) == true) {
                    prefs.edit().putBoolean("offered", true).apply()
                } else {
                    apk?.delete()
                    Toast.makeText(context, R.string.update_install_failed, Toast.LENGTH_LONG).show()
                }
                if (id >= 0) downloader(context).remove(id)
            } finally {
                preparing = false
                if (id != pendingId(context)) ready(context, pendingId(context))
            }
        }
    }

    private fun stage(context: Context, id: Long, checksum: String?): File? {
        val apk = stagedApk(context, id)
        try {
            val valid = if (id == LOCAL_DOWNLOAD) {
                apk.isFile
            } else {
                apk.parentFile?.mkdirs()
                ParcelFileDescriptor.AutoCloseInputStream(
                    downloader(context).openDownloadedFile(id),
                ).use { input ->
                    apk.outputStream().use { output -> copyUpdateApk(input, output, checksum) }
                }
            }
            if (valid) {
                @Suppress("DEPRECATION")
                val info = context.packageManager.getPackageArchiveInfo(apk.path, 0)
                if (info?.packageName == context.packageName) return apk
                Log.w(CHANNEL, "Downloaded APK does not update this app")
            } else {
                Log.w(CHANNEL, "Update APK checksum mismatch")
            }
        } catch (error: Exception) {
            Log.w(CHANNEL, "Could not stage update APK", error)
        }
        apk.delete()
        return null
    }

    private fun notifyReady(context: Context) {
        val manager = notifications(context)
        if (!manager.areNotificationsEnabled()) return
        val title = context.getString(R.string.update_ready)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, title, NotificationManager.IMPORTANCE_HIGH),
            )
        }
        val openApp = PendingIntent.getActivity(
            context, 0,
            Intent(context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        manager.notify(CHANNEL, NOTIFICATION_ID, NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(ServiceR.drawable.ic_service)
            .setContentTitle(title)
            .setContentText(context.getString(R.string.update_open_installer))
            .setContentIntent(openApp)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .build())
    }
}

class UpdateDownloadReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != DownloadManager.ACTION_DOWNLOAD_COMPLETE) return
        // The sender is the system downloads app. Only our saved download ID
        // and a successful DownloadManager row can trigger the update flow.
        UpdateDownload.ready(
            context.applicationContext,
            intent.getLongExtra(DownloadManager.EXTRA_DOWNLOAD_ID, -1L),
        )
    }
}

internal fun copyUpdateApk(input: InputStream, output: OutputStream, checksum: String?): Boolean {
    if (checksum.isNullOrEmpty()) {
        input.copyTo(output)
        return true
    }
    val digest = MessageDigest.getInstance("SHA-256")
    DigestInputStream(input, digest).copyTo(output)
    return digest.digest().joinToString("") { "%02x".format(it) }.equals(checksum, ignoreCase = true)
}
