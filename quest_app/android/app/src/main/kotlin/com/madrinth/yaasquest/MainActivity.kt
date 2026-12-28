package com.madrinth.yaasquest

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.Settings
import android.widget.Toast
import androidx.documentfile.provider.DocumentFile
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream

class MainActivity : FlutterActivity() {
    private val channelName = "yaas/quest_installer"
    private var pendingFolderResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "installApks" -> installApks(call.argument<List<String>>("paths"), result)
                    "pickObbFolder" -> pickObbFolder(result)
                    "copyObbFiles" -> copyObbFiles(
                        call.argument<List<String>>("paths"),
                        call.argument<String>("treeUri"),
                        result
                    )
                    else -> result.notImplemented()
                }
            }
    }

    private fun installApks(paths: List<String>?, result: MethodChannel.Result) {
        if (paths.isNullOrEmpty()) {
            result.error("NO_APKS", "Select at least one APK file.", null)
            return
        }
        val files = paths.map { File(it) }
        if (files.any { !it.isFile || it.extension.lowercase() != "apk" }) {
            result.error("INVALID_APK", "One or more selected APK files are unavailable.", null)
            return
        }
        if (!packageManager.canRequestPackageInstalls()) {
            startActivity(
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName")
                )
            )
            result.error(
                "INSTALL_PERMISSION_REQUIRED",
                "Allow YAAS to install unknown apps in Android settings, then retry.",
                null
            )
            return
        }

        try {
            val archiveInfos = files.map { file ->
                packageManager.getPackageArchiveInfo(
                    file.absolutePath,
                    android.content.pm.PackageManager.GET_META_DATA
                ) ?: throw IllegalArgumentException("Android could not read ${file.name}.")
            }
            val targetPackage = archiveInfos.first().packageName
            if (archiveInfos.any { it.packageName != targetPackage }) {
                throw IllegalArgumentException("All APKs in one install must belong to the same app.")
            }
            val splitNames = archiveInfos.map { it.splitNames?.firstOrNull() }
            val baseIndexes = splitNames.indices.filter { splitNames[it] == null }
            if (baseIndexes.size != 1) {
                throw IllegalArgumentException("Select exactly one base APK and any split APK files.")
            }
            val baseIndex = baseIndexes.single()
            val namedSplits = splitNames.filterNotNull()
            if (namedSplits.size != namedSplits.distinct().size) {
                throw IllegalArgumentException("The selection contains duplicate APK splits.")
            }

            val installer = packageManager.packageInstaller
            val params = android.content.pm.PackageInstaller.SessionParams(
                android.content.pm.PackageInstaller.SessionParams.MODE_FULL_INSTALL
            ).apply {
                setAppPackageName(targetPackage)
            }
            val sessionId = installer.createSession(params)
            installer.openSession(sessionId).use { session ->
                val orderedIndexes = listOf(baseIndex) + files.indices.filter { it != baseIndex }
                orderedIndexes.forEach { index ->
                    val splitName = splitNames[index]
                    val entryName = if (splitName == null) "base.apk" else "split_$splitName.apk"
                    val file = files[index]
                    FileInputStream(file).use { input ->
                        session.openWrite(entryName, 0, file.length()).use { output ->
                            input.copyTo(output)
                            session.fsync(output)
                        }
                    }
                }
                val callback = Intent(this, InstallResultReceiver::class.java).apply {
                    action = InstallResultReceiver.ACTION_INSTALL_RESULT
                    putExtra(InstallResultReceiver.EXTRA_SESSION_ID, sessionId)
                }
                val pendingIntent = android.app.PendingIntent.getBroadcast(
                    this,
                    sessionId,
                    callback,
                    android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_MUTABLE
                )
                session.commit(pendingIntent.intentSender)
            }
            result.success("Install submitted. Confirm the Android package-installer prompt if it appears.")
        } catch (error: Exception) {
            result.error("INSTALL_FAILED", error.localizedMessage ?: "Could not create install session.", null)
        }
    }

    private fun pickObbFolder(result: MethodChannel.Result) {
        if (pendingFolderResult != null) {
            result.error("PICKER_BUSY", "A folder picker is already open.", null)
            return
        }
        pendingFolderResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
            )
        }
        @Suppress("DEPRECATION")
        startActivityForResult(intent, REQUEST_OBB_FOLDER)
    }

    @Deprecated("Deprecated in Android API")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_OBB_FOLDER) return
        val callback = pendingFolderResult
        pendingFolderResult = null
        if (callback == null) return
        if (resultCode != RESULT_OK || data == null) {
            callback.success(null)
            return
        }
        val uri = data.data
        if (uri == null) {
            callback.success(null)
            return
        }
        val flags = data.flags and (
            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        )
        try {
            contentResolver.takePersistableUriPermission(uri, flags)
            callback.success(uri.toString())
        } catch (error: Exception) {
            callback.error("FOLDER_PERMISSION", error.localizedMessage, null)
        }
    }

    private fun copyObbFiles(paths: List<String>?, treeUriText: String?, result: MethodChannel.Result) {
        if (paths.isNullOrEmpty() || treeUriText.isNullOrBlank()) {
            result.error("MISSING_OBB_DATA", "Select OBB files and a destination folder.", null)
            return
        }
        try {
            val destination = DocumentFile.fromTreeUri(this, Uri.parse(treeUriText))
                ?: throw IllegalStateException("The selected folder is no longer available.")
            if (!destination.canWrite()) {
                throw SecurityException("The selected folder is not writable.")
            }
            var copied = 0
            paths.forEach { path ->
                val source = File(path)
                if (!source.isFile || source.extension.lowercase() != "obb") {
                    throw IllegalArgumentException("Invalid OBB file: ${source.name}")
                }
                destination.findFile(source.name)?.delete()
                val target = destination.createFile("application/octet-stream", source.name)
                    ?: throw IllegalStateException("Could not create ${source.name} in the selected folder.")
                contentResolver.openOutputStream(target.uri, "w").use { output ->
                    if (output == null) throw IllegalStateException("Could not open destination for ${source.name}.")
                    FileInputStream(source).use { input -> input.copyTo(output) }
                }
                copied++
            }
            result.success(copied)
        } catch (error: Exception) {
            result.error(
                "OBB_COPY_FAILED",
                error.localizedMessage ?: "Could not copy OBB files. Android may block protected OBB folders.",
                null
            )
        }
    }

    companion object {
        private const val REQUEST_OBB_FOLDER = 4102
    }
}

class InstallResultReceiver : android.content.BroadcastReceiver() {
    override fun onReceive(context: android.content.Context, intent: Intent) {
        val status = intent.getIntExtra(
            android.content.pm.PackageInstaller.EXTRA_STATUS,
            android.content.pm.PackageInstaller.STATUS_FAILURE
        )
        val message = intent.getStringExtra(android.content.pm.PackageInstaller.EXTRA_STATUS_MESSAGE)
        if (status == android.content.pm.PackageInstaller.STATUS_PENDING_USER_ACTION) {
            @Suppress("DEPRECATION")
            val confirmation = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
            confirmation?.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            if (confirmation != null) context.startActivity(confirmation)
            return
        }
        val text = if (status == android.content.pm.PackageInstaller.STATUS_SUCCESS) {
            "App installed successfully."
        } else {
            "Install failed: ${message ?: "Android returned status $status"}"
        }
        Toast.makeText(context, text, Toast.LENGTH_LONG).show()
    }

    companion object {
        const val ACTION_INSTALL_RESULT = "com.madrinth.yaasquest.INSTALL_RESULT"
        const val EXTRA_SESSION_ID = "session_id"
    }
}
