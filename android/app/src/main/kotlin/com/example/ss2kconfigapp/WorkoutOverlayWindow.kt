package com.example.ss2kconfigapp

import android.content.Context
import android.content.Intent
import android.graphics.PixelFormat
import android.os.Build
import android.util.Log
import android.view.Gravity
import android.view.MotionEvent
import android.view.ViewConfiguration
import android.view.WindowManager
import android.view.WindowManager.LayoutParams
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterTextureView
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import kotlin.math.hypot
import kotlin.math.roundToInt

/** Lends the active ride's engine to a transparent window until the activity resumes. */
internal class WorkoutOverlayWindow(
    private val activity: MainActivity,
    private val engine: FlutterEngine,
) {
    private val manager = activity.applicationContext.getSystemService(Context.WINDOW_SERVICE) as WindowManager
    private val rideView = activity.findViewById<FlutterView>(FlutterActivity.FLUTTER_VIEW_ID)
    private val view = FlutterView(activity, FlutterTextureView(activity).apply { isOpaque = false })
    private val display get() = activity.resources.displayMetrics
    private fun dp(value: Int) = (value * display.density).roundToInt()

    @Suppress("DEPRECATION")
    private val params = LayoutParams(
        minOf(dp(240), display.widthPixels),
        minOf(dp(240), display.widthPixels) / 2,
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) LayoutParams.TYPE_APPLICATION_OVERLAY
        else LayoutParams.TYPE_PHONE,
        LayoutParams.FLAG_NOT_FOCUSABLE or LayoutParams.FLAG_HARDWARE_ACCELERATED or LayoutParams.FLAG_KEEP_SCREEN_ON,
        PixelFormat.TRANSLUCENT,
    ).apply {
        gravity = Gravity.TOP or Gravity.LEFT
        x = dp(8)
        y = dp(8)
        title = "SmartSpin2k workout overlay"
    }

    fun show(): Boolean {
        enableDragAndRestore()
        try {
            manager.addView(view, params)
        } catch (error: RuntimeException) {
            // A vendor's window manager or a revoked permission can reject the window.
            Log.w("WorkoutOverlay", "Could not add workout window", error)
            return false
        }
        rideView.detachFromFlutterEngine()
        view.attachToFlutterEngine(engine)
        return true
    }

    fun close(restoreActivity: Boolean = true) {
        view.detachFromFlutterEngine()
        manager.removeViewImmediate(view)
        if (restoreActivity) rideView.attachToFlutterEngine(engine)
    }

    private fun enableDragAndRestore() {
        val slop = ViewConfiguration.get(activity).scaledTouchSlop
        var downX = 0f
        var downY = 0f
        var initialX = 0
        var initialY = 0
        var dragging = false
        view.setOnClickListener {
            activity.startActivity(Intent(activity, MainActivity::class.java).apply {
                addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
            })
        }
        view.setOnTouchListener { _, event ->
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downX = event.rawX
                    downY = event.rawY
                    initialX = params.x
                    initialY = params.y
                    dragging = false
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = event.rawX - downX
                    val dy = event.rawY - downY
                    if (hypot(dx, dy) > slop) dragging = true
                    if (dragging) {
                        params.x = (initialX + dx.roundToInt()).coerceIn(0, maxOf(0, display.widthPixels - params.width))
                        params.y = (initialY + dy.roundToInt()).coerceIn(0, maxOf(0, display.heightPixels - params.height))
                        manager.updateViewLayout(view, params)
                    }
                }
                MotionEvent.ACTION_UP -> if (!dragging) view.performClick()
            }
            true
        }
    }
}
