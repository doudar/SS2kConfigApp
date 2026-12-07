package com.example.ss2kconfigapp

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.core.content.FileProvider
import java.io.File
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodChannel

class UpdateFileProvider : FileProvider()

class MainActivity: FlutterActivity() {
	private val powerChannelName = "com.example.ss2kconfigapp/power"
	private var workoutOverlayChannel: MethodChannel? = null
	private var workoutOverlay: WorkoutOverlayWindow? = null
	private var pendingOverlayPermission: MethodChannel.Result? = null

	override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
		super.configureFlutterEngine(flutterEngine)

		MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.smartspin2k.app/update")
			.setMethodCallHandler { call, result ->
				if (call.method != "installApk") {
					result.notImplemented()
					return@setMethodCallHandler
				}
				try {
					val file = File(cacheDir, "app-updates/update.apk")
					val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
					startActivity(Intent(Intent.ACTION_VIEW).apply {
						setDataAndType(uri, "application/vnd.android.package-archive")
						addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
					})
					result.success(null)
				} catch (e: Exception) {
					result.error("install_failed", e.localizedMessage, null)
				}
			}

		workoutOverlayChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.smartspin2k.app/workout_overlay").apply {
			setMethodCallHandler { call, result ->
				when (call.method) {
					"isSupported" -> result.success(true)
					"requestPermission" -> requestOverlayPermission(result)
					"enter" -> result.success(openOverlay(flutterEngine))
					"close" -> {
						closeOverlay()
						result.success(null)
					}
					else -> result.notImplemented()
				}
			}
		}

		MethodChannel(flutterEngine.dartExecutor.binaryMessenger, powerChannelName)
			.setMethodCallHandler { call, result ->
				when (call.method) {
					"getPelotonDeviceInfo" -> {
						result.success(getPelotonDeviceInfo())
					}
					"isIgnoringBatteryOptimizations" -> {
						result.success(isIgnoringBatteryOptimizations())
					}
					"requestIgnoreBatteryOptimizations" -> {
						requestIgnoreBatteryOptimizations()
						result.success(true)
					}
					else -> result.notImplemented()
				}
			}
	}

	private fun requestOverlayPermission(result: MethodChannel.Result) {
		if (Settings.canDrawOverlays(this) || pendingOverlayPermission != null) {
			result.success(Settings.canDrawOverlays(this))
			return
		}
		pendingOverlayPermission = result
		try {
			startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:$packageName")))
		} catch (_: ActivityNotFoundException) {
			finishPermissionRequest()
		} catch (_: SecurityException) {
			finishPermissionRequest()
		}
	}

	private fun finishPermissionRequest() {
		pendingOverlayPermission?.success(Settings.canDrawOverlays(this))
		pendingOverlayPermission = null
	}

	private fun openOverlay(engine: FlutterEngine): Boolean {
		if (!Settings.canDrawOverlays(this) || isFinishing || !hasWindowFocus()) return false
		if (workoutOverlay != null) return true
		val overlay = WorkoutOverlayWindow(this, engine)
		if (!overlay.show()) return false
		workoutOverlay = overlay
		if (moveTaskToBack(true)) return true
		closeOverlay()
		return false
	}

	private fun closeOverlay() {
		val overlay = workoutOverlay ?: return
		overlay.close()
		workoutOverlay = null
		workoutOverlayChannel?.invokeMethod("modeChanged", false)
	}

	// The activity is stopped while the same engine is drawing the visible overlay.
	override fun shouldDispatchAppLifecycleState() = workoutOverlay == null

	override fun onResume() {
		closeOverlay()
		super.onResume()
	}

	override fun onWindowFocusChanged(hasFocus: Boolean) {
		super.onWindowFocusChanged(hasFocus)
		if (hasFocus) finishPermissionRequest()
	}

	override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
		workoutOverlay?.close(restoreActivity = false)
		workoutOverlay = null
		pendingOverlayPermission?.success(false)
		pendingOverlayPermission = null
		workoutOverlayChannel?.setMethodCallHandler(null)
		workoutOverlayChannel = null
		super.cleanUpFlutterEngine(flutterEngine)
	}

	private fun getPelotonDeviceInfo(): Map<String, Any> {
		val identifiers = listOf(
			Build.MODEL,
			Build.PRODUCT,
			Build.DEVICE,
		).map { it.lowercase() }

		val isPelotonBrand =
			Build.BRAND.equals("Peloton", ignoreCase = true) ||
				Build.MANUFACTURER.equals("Peloton", ignoreCase = true)
		val isPelotonModel = identifiers.any { identifier ->
			identifier.startsWith("pltn-") ||
				identifier.startsWith("rb1v") ||
				identifier.startsWith("ttr") ||
				identifier.startsWith("tc1vs") ||
				identifier == "qbert" ||
				identifier == "quartz"
		}
		val isPelotonBuild = Build.FINGERPRINT.startsWith(
			"Peloton/",
			ignoreCase = true,
		)

		return mapOf(
			"isPeloton" to (isPelotonBrand || isPelotonModel || isPelotonBuild),
			"brand" to Build.BRAND,
			"manufacturer" to Build.MANUFACTURER,
			"model" to Build.MODEL,
			"product" to Build.PRODUCT,
			"device" to Build.DEVICE,
			"fingerprint" to Build.FINGERPRINT,
			"androidSdk" to Build.VERSION.SDK_INT,
		)
	}

	private fun isIgnoringBatteryOptimizations(): Boolean {
		if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
			return true
		}

		val powerManager = getSystemService(Context.POWER_SERVICE) as PowerManager
		return powerManager.isIgnoringBatteryOptimizations(packageName)
	}

	private fun requestIgnoreBatteryOptimizations() {
		if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M || isIgnoringBatteryOptimizations()) {
			return
		}

		val intent = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
			data = Uri.parse("package:$packageName")
		}
		startActivity(intent)
	}
}
