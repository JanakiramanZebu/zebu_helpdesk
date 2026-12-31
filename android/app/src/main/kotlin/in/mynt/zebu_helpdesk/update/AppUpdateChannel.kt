package `in`.mynt.zebu_helpdesk.update

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * The in-app updater's platform side (Dart: `lib/core/update/app_update_bridge.dart`).
 *
 * Nothing here installs anything by itself: [installApk] hands a verified APK
 * to the Android package installer, which asks the user to confirm.
 */
class AppUpdateChannel(private val activity: Activity) : MethodChannel.MethodCallHandler {

    private var channel: MethodChannel? = null

    fun attach(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, CHANNEL).also { it.setMethodCallHandler(this) }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "canRequestPackageInstalls" -> result.success(canRequestPackageInstalls())
                "openInstallPermissionSettings" -> {
                    openInstallPermissionSettings()
                    result.success(true)
                }
                "installApk" -> {
                    installApk(requireNotNull(call.argument<String>("path")) { "installApk needs a path." })
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("APP_UPDATE_ERROR", e.message, e::class.java.simpleName)
        }
    }

    /**
     * Below Android 8 there is no per-app grant: the global "Unknown sources"
     * switch applies and the installer itself walks the user to it.
     */
    private fun canRequestPackageInstalls(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            activity.packageManager.canRequestPackageInstalls()

    private fun openInstallPermissionSettings() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            activity.startActivity(Intent(Settings.ACTION_SECURITY_SETTINGS))
            return
        }
        try {
            activity.startActivity(
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:${activity.packageName}"),
                ),
            )
        } catch (e: ActivityNotFoundException) {
            // Some OEM builds lack the per-app screen; the general list is next best.
            activity.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES))
        }
    }

    private fun installApk(path: String) {
        val file = File(path)
        require(file.isFile) { "No APK at $path" }
        val uri = FileProvider.getUriForFile(
            activity,
            "${activity.packageName}.appupdate.fileprovider",
            file,
        )
        activity.startActivity(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK),
        )
    }

    private companion object {
        const val CHANNEL = "in.mynt.zebu_helpdesk/app_update"
    }
}

/**
 * Serves only the downloaded update APK (`res/xml/app_update_paths.xml`) to the
 * package installer. A subclass, so it cannot collide with a plugin's
 * FileProvider in the merged manifest.
 */
class AppUpdateFileProvider : FileProvider()
