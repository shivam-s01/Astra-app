// ─────────────────────────────────────────────────────────────────
// Astra Music (Aurum) — Proprietary Software
// Copyright (c) 2026 Shivam Sharma. All rights reserved.
// Unauthorized copying, modification, distribution, or use of this
// file, via any medium, is strictly prohibited. See LICENSE.
// ─────────────────────────────────────────────────────────────────

package com.aurum.music

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import androidx.activity.ComponentActivity
import androidx.annotation.RequiresApi
import androidx.core.content.ContextCompat
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel

object ScreenshotWatcher {
    private const val CHANNEL = "com.aurum.music/screenshot"

    private val main = Handler(Looper.getMainLooper())
    private var sink: EventChannel.EventSink? = null
    private var attached: ComponentActivity? = null
    private var lastFire = 0L
    private var captureCallback: Any? = null
    private var observer: ContentObserver? = null

    fun attach(activity: ComponentActivity, engine: FlutterEngine) {
        EventChannel(engine.dartExecutor.binaryMessenger, CHANNEL).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    sink = events
                }

                override fun onCancel(arguments: Any?) {
                    sink = null
                }
            }
        )
        if (attached === activity) return
        attached = activity
        activity.lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onStart(owner: LifecycleOwner) {
                start(activity)
            }

            override fun onStop(owner: LifecycleOwner) {
                stop(activity)
            }

            override fun onDestroy(owner: LifecycleOwner) {
                stop(activity)
                sink = null
                attached = null
                owner.lifecycle.removeObserver(this)
            }
        })
    }

    private fun start(activity: Activity) {
        stop(activity)
        if (Build.VERSION.SDK_INT >= 34) startCapture(activity) else startObserver(activity)
    }

    private fun stop(activity: Activity) {
        if (Build.VERSION.SDK_INT >= 34) stopCapture(activity)
        observer?.let {
            try {
                activity.contentResolver.unregisterContentObserver(it)
            } catch (_: Throwable) {
            }
        }
        observer = null
    }

    @RequiresApi(34)
    private fun startCapture(activity: Activity) {
        try {
            val callback = Activity.ScreenCaptureCallback { emit(1500L) }
            activity.registerScreenCaptureCallback(activity.mainExecutor, callback)
            captureCallback = callback
        } catch (_: Throwable) {
        }
    }

    @RequiresApi(34)
    private fun stopCapture(activity: Activity) {
        (captureCallback as? Activity.ScreenCaptureCallback)?.let {
            try {
                activity.unregisterScreenCaptureCallback(it)
            } catch (_: Throwable) {
            }
        }
        captureCallback = null
    }

    private fun startObserver(activity: Activity) {
        if (!canReadImages(activity)) return
        val obs = object : ContentObserver(main) {
            override fun onChange(selfChange: Boolean, uri: Uri?) {
                if (recentScreenshot(activity)) emit(6000L)
            }
        }
        try {
            activity.contentResolver.registerContentObserver(
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                true,
                obs
            )
            observer = obs
        } catch (_: Throwable) {
        }
    }

    private fun canReadImages(context: Context): Boolean {
        val permission = if (Build.VERSION.SDK_INT >= 33) {
            Manifest.permission.READ_MEDIA_IMAGES
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }
        return ContextCompat.checkSelfPermission(context, permission) ==
            PackageManager.PERMISSION_GRANTED
    }

    private fun recentScreenshot(context: Context): Boolean {
        val since = System.currentTimeMillis() / 1000 - 8
        val pathColumn = if (Build.VERSION.SDK_INT >= 29) {
            MediaStore.Images.Media.RELATIVE_PATH
        } else {
            MediaStore.Images.Media.DATA
        }
        val columns = arrayOf(MediaStore.Images.Media.DISPLAY_NAME, pathColumn)
        return try {
            context.contentResolver.query(
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                columns,
                "${MediaStore.Images.Media.DATE_ADDED} >= ?",
                arrayOf(since.toString()),
                "${MediaStore.Images.Media.DATE_ADDED} DESC"
            )?.use { cursor ->
                var hit = false
                while (!hit && cursor.moveToNext()) {
                    val name = (cursor.getString(0) ?: "").lowercase()
                    val path = (cursor.getString(1) ?: "").lowercase()
                    hit = name.contains("screenshot") || path.contains("screenshot")
                }
                hit
            } ?: false
        } catch (_: Throwable) {
            false
        }
    }

    private fun emit(gapMs: Long) {
        val now = System.currentTimeMillis()
        if (now - lastFire < gapMs) return
        lastFire = now
        main.post { sink?.success(true) }
    }
}
