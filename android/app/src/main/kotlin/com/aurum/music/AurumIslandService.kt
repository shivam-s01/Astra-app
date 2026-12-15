// ─────────────────────────────────────────────────────────────────
// Astra Music (Aurum) — Proprietary Software
// Copyright (c) 2026 Shivam Sharma. All rights reserved.
// Unauthorized copying, modification, distribution, or use of this
// file, via any medium, is strictly prohibited. See LICENSE.
// ─────────────────────────────────────────────────────────────────

package com.aurum.music

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.TimeInterpolator
import android.animation.ValueAnimator
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.res.ColorStateList
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorFilter
import android.graphics.Paint
import android.graphics.Outline
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.TransitionDrawable
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import androidx.annotation.RequiresApi
import android.provider.Settings
import android.os.IBinder
import android.util.Log
import android.util.LruCache
import android.view.DisplayCutout
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.LayoutInflater
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.View
import android.view.ViewGroup
import android.view.ViewOutlineProvider
import android.view.ViewTreeObserver
import android.view.WindowManager
import android.view.animation.AccelerateDecelerateInterpolator
import android.view.animation.DecelerateInterpolator
import android.view.animation.LinearInterpolator
import android.view.animation.OvershootInterpolator
import android.view.animation.PathInterpolator
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.SeekBar
import android.widget.TextView
import androidx.core.graphics.ColorUtils
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.common.Timeline
import androidx.palette.graphics.Palette
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.net.URL
import java.util.Locale
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.random.Random

class AurumIslandService : Service() {
    companion object {
        private const val TAG = "AurumIslandService"
        private const val AUTO_COLLAPSE_MS = 6_000L

        private const val WAVE_MIN_SCALE = 0.28f
        private const val WAVE_MAX_SCALE = 1.0f
        private const val WAVE_ANIM_MIN_MS = 280L
        private const val WAVE_ANIM_MAX_MS = 460L
        private val WAVE_IDLE_SCALES = floatArrayOf(0.40f, 0.70f, 0.52f)

        private const val PLAY_POP_SCALE = 1.16f
        private const val PLAY_POP_MS = 240L

        private const val EXPAND_MS = 520L
        private const val EXTRA_BOTTOM_DP = 14f
        private const val COLLAPSE_MS = 320L
        private const val CARD_RADIUS_DP = 34f
        private const val ART_RADIUS_DP = 12f
        private const val THUMB_RADIUS_DP = 8f
        private const val THUMB_GAP_DP = 8f

        private const val UP_NEXT_COUNT = 4
        private const val CARD_MAX_WIDTH_DP = 344f
        private const val CARD_SIDE_MARGIN_DP = 12f
        private const val CARD_BASE_TOP_PAD_DP = 20f

        private const val PILL_HIT_X_DP = 18f
        private const val PILL_HIT_BOTTOM_DP = 16f

        private const val LONG_PRESS_MS = 380L
        private const val TAP_SLOP_DP = 18f
        private const val SWIPE_EXPAND_DP = 14f
        private const val MAGNET_IN_DP = 16f
        private const val MAGNET_OUT_DP = 28f
        private const val CAMERA_LOCK_DP = 16f

        private const val PREFS_NAME = "FlutterSharedPreferences"
        private const val KEY_X = "flutter.island_x_dp"
        private const val KEY_Y = "flutter.island_y_dp"
        private const val KEY_WIDTH = "flutter.island_width_dp"
        private const val KEY_HEIGHT = "flutter.island_height_dp"
        private const val KEY_COLOR = "flutter.island_accent_color"

        private const val DOUBLE_PREFIX = "VGhpcyBpcyB0aGUgcHJlZml4IGZvciBEb3VibGUu"

        private const val DEFAULT_X_DP = 0f
        private const val DEFAULT_Y_DP = 8f
        private const val DEFAULT_WIDTH_DP = 101f
        private const val DEFAULT_HEIGHT_DP = 32f
        private const val DEFAULT_ACCENT = 0xFFB89640.toInt()
        private const val DEFAULT_CARD_BASE = 0xFF13121C.toInt()

        @Volatile
        var isRunning: Boolean = false
            private set

        @Volatile
        private var activeInstance: AurumIslandService? = null

        fun refreshCustomizationNow() {
            activeInstance?.reapplyCustomization()
        }

        fun setHiddenForForeground(hidden: Boolean) {
            activeInstance?.applyForegroundHidden(hidden)
        }
    }

    private data class IslandPrefs(
        val xDp: Float,
        val yDp: Float,
        val widthDp: Float,
        val heightDp: Float,
        val accentColor: Int,
    )

    private data class UpNext(
        val exists: Boolean,
        val artUrl: String?,
        val queueIndex: Int,
        val window: Int,
        val title: String = "",
        val artist: String = "",
    )

    private class MorphSpec(
        val pillRect: RectF,
        val cardRect: RectF,
        val pillRadius: Float,
        val cardRadius: Float,
    )

    /** Thin progress ring drawn over the pill artwork (foreground drawable). */
    private class ProgressRingDrawable(
        private val strokePx: Float,
        private val ringColor: Int,
        private val trackColor: Int,
    ) : Drawable() {
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeCap = Paint.Cap.ROUND
        }
        private val box = RectF()
        var progress: Float = 0f
            set(value) {
                val v = value.coerceIn(0f, 1f)
                if (v != field) {
                    field = v
                    invalidateSelf()
                }
            }

        override fun draw(canvas: Canvas) {
            val b = bounds
            val inset = strokePx / 2f
            box.set(b.left + inset, b.top + inset, b.right - inset, b.bottom - inset)
            paint.strokeWidth = strokePx
            paint.color = trackColor
            canvas.drawArc(box, 0f, 360f, false, paint)
            if (progress > 0f) {
                paint.color = ringColor
                canvas.drawArc(box, -90f, 360f * progress, false, paint)
            }
        }

        override fun setAlpha(alpha: Int) {}
        override fun setColorFilter(colorFilter: ColorFilter?) {}
        @Deprecated("Deprecated in Java")
        override fun getOpacity(): Int = PixelFormat.TRANSLUCENT
    }

    private class Morph {
        var l = 0f
        var t = 0f
        var r = 0f
        var b = 0f
        var rad = 0f
    }

    private lateinit var windowManager: WindowManager
    private lateinit var prefs: SharedPreferences
    private var pillView: View? = null
    private var expandedView: View? = null
    private var isExpanded = false

    private val dyingViews = HashSet<View>()

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var autoCollapseJob: Job? = null
    private var seekTicker: Job? = null
    private var artworkJob: Job? = null
    private var likeSyncJob: Job? = null
    private var isUserScrubbing = false
    private var refreshPosted = false

    private var lastArtworkUrl: String? = null
    private val artworkFailedAt = HashMap<String, Long>()
    private var lastArtworkBitmap: Bitmap? = null
    private var currentExpandedTint: Int = DEFAULT_CARD_BASE
    private var currentAccent: Int = DEFAULT_ACCENT

    private var playerListener: Player.Listener? = null
    private var listenedPlayer: Player? = null
    private var hiddenForForeground = false

    private val barAnimators = arrayOfNulls<ValueAnimator>(3)
    private var waveBarsRunning = false
    private var thumbPulseAnimator: ValueAnimator? = null

    private var cachedCutout: Rect? = null
    private var upNextSlots: List<UpNext> = emptyList()
    private var thumbSizePx = 0
    private val thumbCache = LruCache<String, Bitmap>(32)
    private val thumbLoading = HashSet<String>()
    private val thumbFailed = HashSet<String>()

    private var pillW = 0
    private var pillH = 0

    private var cardAnimator: ValueAnimator? = null
    private var cardOpenness = 1f
    private var entranceDone = true

    private var upNextExpanded = false
    private var moreAnimator: ValueAnimator? = null
    private var tintAnimator: ValueAnimator? = null
    private var listBottom = 0f
    private var cardPillOffsetX = 0
    private var dragMorph: Morph? = null
    private var dragRange = 1f
    private var pillRing: ProgressRingDrawable? = null
    private var ringTicker: Job? = null

    // Underdamped spring step response (about 4.6% overshoot) - the card's height
    // stretches a hair past its final size and settles, like the iOS island.
    private val springInterpolator = TimeInterpolator { t ->
        val z = 0.7f
        val w0 = 12f
        val wd = w0 * sqrt(1f - z * z)
        val e = exp(-z * w0 * t)
        1f - e * (cos(wd * t) + (z * w0 / wd) * sin(wd * t))
    }

    private val expandInterpolator = PathInterpolator(0.22f, 1f, 0.36f, 1f)
    private val collapseInterpolator = PathInterpolator(0.4f, 0f, 0.1f, 1f)

    private fun rawFloat(key: String): Float? {
        val raw = try { prefs.all[key] } catch (_: Throwable) { null }
        val v: Float? = when (raw) {
            is Number -> raw.toFloat()
            is String -> raw.removePrefix(DOUBLE_PREFIX).toFloatOrNull()
            else -> null
        }
        return if (v == null || v.isNaN() || v.isInfinite()) null else v
    }

    private fun hasCustomPosition(): Boolean {
        val x = rawFloat(KEY_X)
        val y = rawFloat(KEY_Y)
        if (x == null && y == null) return false
        return abs((x ?: DEFAULT_X_DP) - DEFAULT_X_DP) > 0.5f ||
            abs((y ?: DEFAULT_Y_DP) - DEFAULT_Y_DP) > 0.5f
    }

    private fun readPrefs(): IslandPrefs {
        fun safeFloat(key: String, default: Float): Float = rawFloat(key) ?: default

        val widthDp = safeFloat(KEY_WIDTH, DEFAULT_WIDTH_DP).coerceIn(90f, 360f)
        val heightDp = safeFloat(KEY_HEIGHT, DEFAULT_HEIGHT_DP).coerceIn(32f, 96f)
        var xDp = safeFloat(KEY_X, DEFAULT_X_DP).coerceIn(-500f, 500f)
        var yDp = safeFloat(KEY_Y, DEFAULT_Y_DP).coerceIn(0f, 900f)
        val accent = try {
            (prefs.all[KEY_COLOR] as? Number)?.toInt() ?: DEFAULT_ACCENT
        } catch (_: Throwable) {
            DEFAULT_ACCENT
        }

        val cam = findCameraCutout()
        if (cam != null) {
            val d = resources.displayMetrics.density
            val sw = resources.displayMetrics.widthPixels
            val camXdp = (cam.exactCenterX() - sw / 2f) / d
            val camYdp = max(0f, cam.exactCenterY() - dpToPx(heightDp) / 2f) / d
            val nearCamera = abs(xDp - camXdp) < CAMERA_LOCK_DP && abs(yDp - camYdp) < CAMERA_LOCK_DP
            if (!hasCustomPosition() || nearCamera) {
                xDp = camXdp
                yDp = camYdp
            }
        }
        return IslandPrefs(xDp, yDp, widthDp, heightDp, accent)
    }

    private fun savePosition(xPx: Int, yPx: Int, lockedToCamera: Boolean) {
        val d = resources.displayMetrics.density
        val xDp = if (lockedToCamera) DEFAULT_X_DP.toDouble() else (xPx / d).toDouble()
        val yDp = if (lockedToCamera) DEFAULT_Y_DP.toDouble() else (yPx / d).toDouble()
        prefs.edit()
            .putString(KEY_X, DOUBLE_PREFIX + xDp.toString())
            .putString(KEY_Y, DOUBLE_PREFIX + yDp.toString())
            .apply()
    }

    private fun findCameraCutout(): Rect? {
        cachedCutout?.let { return it }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return null

        val fromWindowManager: DisplayCutout? = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                windowManager.currentWindowMetrics.windowInsets.displayCutout
            } else {
                null
            }
        } catch (_: Throwable) {
            null
        }
        val dc: DisplayCutout = fromWindowManager
            ?: try { (pillView ?: expandedView)?.rootWindowInsets?.displayCutout } catch (_: Throwable) { null }
            ?: return null

        val sw = resources.displayMetrics.widthPixels
        val maxTop = dpToPx(72f)
        fun plausible(r: Rect): Boolean = !r.isEmpty && r.top < maxTop && r.width() < sw / 2

        var cam: Rect? = null

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            cam = try {
                val path = DisplayCutout::class.java.getMethod("getCutoutPath").invoke(dc) as? Path
                if (path != null) {
                    val rf = RectF()
                    path.computeBounds(rf, true)
                    Rect(rf.left.roundToInt(), rf.top.roundToInt(), rf.right.roundToInt(), rf.bottom.roundToInt())
                        .takeIf { plausible(it) }
                } else {
                    null
                }
            } catch (_: Throwable) {
                null
            }
        }
        if (cam == null) {
            cam = try { dc.boundingRectTop.takeIf { plausible(it) } } catch (_: Throwable) { null }
        }
        if (cam == null) {
            cam = try {
                dc.boundingRects
                    .filter { plausible(it) }
                    .minByOrNull { abs(it.centerX() - sw / 2) }
            } catch (_: Throwable) {
                null
            }
        }
        if (cam != null) cachedCutout = cam
        return cam
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        windowManager = getSystemService(Context.WINDOW_SERVICE) as WindowManager
        prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        isRunning = true
        activeInstance = this
        addPillView()
        ensurePlayerListener()
        refreshFromPlayer()
        if (hiddenForForeground) pillView?.visibility = View.GONE
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int = START_NOT_STICKY

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        cachedCutout = null
        reapplyCustomization()
    }

    override fun onDestroy() {
        unregisterPlayerListener()
        autoCollapseJob?.cancel()
        seekTicker?.cancel()
        artworkJob?.cancel()
        likeSyncJob?.cancel()
        cardAnimator?.cancel()
        tintAnimator?.cancel()
        moreAnimator?.cancel()
        ringTicker?.cancel()
        scope.coroutineContext[Job]?.cancel()
        stopWaveBars()
        removePillView()
        removeExpandedView()
        purgeDyingViews()
        lastArtworkBitmap = null
        thumbCache.evictAll()
        thumbLoading.clear()
        isRunning = false
        if (activeInstance === this) activeInstance = null
        super.onDestroy()
    }

    private fun removeWindowSafely(v: View?) {
        if (v == null) return
        try { windowManager.removeView(v) } catch (_: Throwable) {}
    }

    private fun purgeDyingViews() {
        for (v in dyingViews.toList()) {
            v.animate().cancel()
            removeWindowSafely(v)
        }
        dyingViews.clear()
    }

    private fun reapplyCustomization() {
        val snapshot = readPrefs()
        pillView?.let { view ->
            val params = view.layoutParams as? WindowManager.LayoutParams ?: return@let
            applyPillCustomization(view, params, snapshot)
            try { windowManager.updateViewLayout(view, params) } catch (_: Throwable) {}
        }
        expandedView?.let { view ->
            val params = view.layoutParams as? WindowManager.LayoutParams ?: return@let
            applyCardCustomization(view, params, snapshot)
            try { windowManager.updateViewLayout(view, params) } catch (_: Throwable) {}
        }
    }

    private fun applyForegroundHidden(hidden: Boolean) {
        hiddenForForeground = hidden
        val visibility = if (hidden) View.GONE else View.VISIBLE
        if (hidden) {
            cardAnimator?.cancel()
            pillView?.animate()?.cancel()
            expandedView?.animate()?.cancel()
            purgeDyingViews()
        }
        pillView?.visibility = visibility
        expandedView?.visibility = visibility
        if (hidden) {
            autoCollapseJob?.cancel()
            seekTicker?.cancel()
            isExpanded = false
            expandedView?.let { removeWindowSafely(it) }
            expandedView = null
        } else {
            if (!isExpanded && pillView == null) addPillView()
            reapplyCustomization()
            pillView?.let {
                it.animate().cancel()
                it.alpha = 1f
                it.scaleX = 1f
                it.scaleY = 1f
                it.visibility = View.VISIBLE
            }
            refreshFromPlayer()
        }
    }

    private fun ensurePlayerListener() {
        val player = AurumMediaSessionService.sharedEngine?.player ?: return
        if (playerListener != null && listenedPlayer === player) return
        unregisterPlayerListener()
        val listener = object : Player.Listener {
            override fun onIsPlayingChanged(isPlaying: Boolean) { postRefresh() }
            override fun onMediaMetadataChanged(mediaMetadata: MediaMetadata) { postRefresh() }
            override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) { postRefresh() }
            override fun onShuffleModeEnabledChanged(shuffleModeEnabled: Boolean) { postRefresh() }
            override fun onTimelineChanged(timeline: Timeline, reason: Int) { postRefresh() }
            override fun onPlaybackStateChanged(playbackState: Int) { postRefresh() }
        }
        player.addListener(listener)
        playerListener = listener
        listenedPlayer = player
    }

    private fun unregisterPlayerListener() {
        playerListener?.let { listenedPlayer?.removeListener(it) }
        playerListener = null
        listenedPlayer = null
    }

    private fun postRefresh() {
        if (refreshPosted) return
        refreshPosted = true
        scope.launch {
            refreshPosted = false
            refreshFromPlayer()
        }
    }

    private fun attachPillRing(iv: ImageView) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            pillRing = null
            return
        }
        val ring = ProgressRingDrawable(dpToPx(1.6f).toFloat(), 0xF2FFFFFF.toInt(), 0x33FFFFFF)
        iv.foreground = ring
        pillRing = ring
        updatePillRing()
    }

    private fun updatePillRing() {
        val ring = pillRing ?: return
        val p = AurumMediaSessionService.sharedEngine?.player ?: return
        val d = p.duration
        ring.progress = if (d > 0) p.currentPosition.toFloat() / d.toFloat() else 0f
    }

    private fun syncRingTicker(isPlaying: Boolean) {
        updatePillRing()
        if (!isPlaying || pillView == null) {
            ringTicker?.cancel()
            ringTicker = null
            return
        }
        if (ringTicker?.isActive == true) return
        ringTicker = scope.launch {
            while (pillView != null) {
                delay(2000L)
                updatePillRing()
                if (AurumMediaSessionService.sharedEngine?.player?.isPlaying != true) break
            }
        }
    }

    private fun setTextIfChanged(tv: TextView?, value: String) {
        if (tv != null && tv.text?.toString() != value) tv.text = value
    }

    private fun setSeekThumbAlpha(sb: SeekBar, a: Int) {
        sb.thumb?.mutate()?.alpha = a
        sb.invalidate()
    }

    private fun animateSeekThumb(sb: SeekBar, show: Boolean) {
        val from = sb.thumb?.alpha ?: 0
        ValueAnimator.ofInt(from, if (show) 255 else 0).apply {
            duration = 140L
            addUpdateListener { setSeekThumbAlpha(sb, it.animatedValue as Int) }
            start()
        }
    }

    private fun crossfadeText(tv: TextView?, value: String) {
        if (tv == null) return
        tv.tag = value
        if (tv.text.toString() == value) return
        if (!tv.isAttachedToWindow || tv.alpha < 0.99f || !entranceDone) {
            tv.text = value
            return
        }
        tv.animate().cancel()
        tv.animate().alpha(0f).setDuration(90L).withEndAction {
            tv.text = (tv.tag as? String) ?: value
            tv.isSelected = true
            tv.animate().alpha(1f).setDuration(190L).start()
        }.start()
    }

    private fun refreshFromPlayer() {
        ensurePlayerListener()
        val engine = AurumMediaSessionService.sharedEngine
        val player = engine?.player
        val metadata = player?.mediaMetadata
        val hasSong = player != null && player.mediaItemCount > 0 &&
            !metadata?.title?.toString().isNullOrEmpty()

        if (!hasSong || player == null) {
            stopWaveBars()
            return
        }

        val title = metadata?.title?.toString() ?: ""
        val artist = metadata?.artist?.toString() ?: ""
        val artworkUri = metadata?.artworkUri?.toString()
        val isPlaying = player.isPlaying

        if (pillView != null) {
            startOrStopWaveBars(isPlaying)
            syncRingTicker(isPlaying)
        }

        expandedView?.let { view ->
            view.findViewById<TextView>(R.id.island_expanded_title)?.let {
                crossfadeText(it, title)
                it.isSelected = true
            }
            crossfadeText(view.findViewById<TextView>(R.id.island_expanded_artist), artist)
            setPlayPauseState(view, isPlaying, animate = false)
            updateSeekbar(player)
            updateQueueThumbnails(player)
            updateLikeIcon(view)
            updateShuffleIcon(view, player.shuffleModeEnabled)
            updateRouteIcon(view)
        }

        val failedAt = artworkUri?.let { artworkFailedAt[it] }
        val coolingDown = failedAt != null &&
            android.os.SystemClock.elapsedRealtime() - failedAt < 300_000L
        if (artworkUri != lastArtworkUrl && !coolingDown) {
            lastArtworkUrl = artworkUri
            loadArtwork(artworkUri)
        }
    }

    private fun updateSeekbar(player: Player?) {
        if (player == null || isUserScrubbing) return
        val view = expandedView ?: return
        val duration = player.duration.takeIf { it > 0 } ?: 1L
        val position = player.currentPosition.coerceIn(0L, duration)
        view.findViewById<SeekBar>(R.id.island_expanded_seekbar)?.apply {
            if (max != 1000) max = 1000
            progress = ((position.toDouble() / duration.toDouble()) * 1000).toInt()
        }
        setTextIfChanged(view.findViewById<TextView>(R.id.island_expanded_position), formatMs(position))
        setTextIfChanged(
            view.findViewById<TextView>(R.id.island_expanded_duration),
            if (player.duration > 0) formatMs(player.duration) else "0:00",
        )
    }

    private fun formatMs(ms: Long): String {
        val totalSec = ms / 1000
        return String.format(Locale.US, "%d:%02d", totalSec / 60, totalSec % 60)
    }

    private fun startSeekTicker() {
        seekTicker?.cancel()
        seekTicker = scope.launch {
            while (isExpanded) {
                updateSeekbar(AurumMediaSessionService.sharedEngine?.player)
                delay(250)
            }
        }
    }

    private fun updateLikeIcon(view: View) {
        val engine = AurumMediaSessionService.sharedEngine ?: return
        setLikeIcon(view, engine.isCurrentSongLiked(), animate = false)
    }

    private fun setLikeIcon(view: View, liked: Boolean, animate: Boolean) {
        val icon = view.findViewById<ImageView>(R.id.island_expanded_like) ?: return
        icon.setImageResource(if (liked) R.drawable.ic_like_filled else R.drawable.ic_like_outline)
        icon.setColorFilter(if (liked) currentAccent else Color.WHITE)
        if (!animate) return
        icon.animate().cancel()
        icon.scaleX = 0.8f
        icon.scaleY = 0.8f
        icon.animate()
            .scaleX(1f).scaleY(1f)
            .setDuration(260L)
            .setInterpolator(OvershootInterpolator(3f))
            .start()
    }

    private fun updateShuffleIcon(view: View, on: Boolean) {
        view.findViewById<ImageView>(R.id.island_expanded_shuffle)?.setColorFilter(
            if (on) currentAccent else Color.argb(0x8C, 255, 255, 255)
        )
    }

    private fun openOutputSwitcher(): Boolean {
        if (Build.VERSION.SDK_INT >= 34) {
            if (showSystemOutputSwitcherApi34()) return true
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            try {
                startActivity(
                    Intent("com.android.settings.panel.action.MEDIA_OUTPUT")
                        .putExtra("com.android.settings.panel.extra.PACKAGE_NAME", packageName)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                )
                return true
            } catch (_: Throwable) {}
        }
        return try {
            startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            true
        } catch (e: Throwable) {
            Log.w(TAG, "openOutputSwitcher failed: ${e.message}")
            false
        }
    }

    @RequiresApi(34)
    private fun showSystemOutputSwitcherApi34(): Boolean = try {
        android.media.MediaRouter2.getInstance(this).showSystemOutputSwitcher()
    } catch (_: Throwable) {
        false
    }

    private fun updateRouteIcon(view: View) {
        val icon = view.findViewById<ImageView>(R.id.island_expanded_route_icon) ?: return
        val engine = AurumMediaSessionService.sharedEngine
        if (engine?.isCasting() == true) {
            icon.setImageResource(R.drawable.ic_island_speaker)
            icon.alpha = 1f
            return
        }
        val isBluetooth = try {
            val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            am?.getDevices(AudioManager.GET_DEVICES_OUTPUTS)?.any {
                it.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
                    it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                    (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && it.type == AudioDeviceInfo.TYPE_BLE_HEADSET)
            } ?: false
        } catch (_: Throwable) {
            false
        }
        icon.setImageResource(if (isBluetooth) R.drawable.ic_island_bluetooth else R.drawable.ic_island_speaker)
        icon.alpha = if (isBluetooth) 1f else 0.7f
    }

    private fun setPlayPauseState(view: View, isPlaying: Boolean, animate: Boolean) {
        val icon = view.findViewById<ImageView>(R.id.island_expanded_play_pause) ?: return
        val resId = if (isPlaying) R.drawable.ic_widget_pause else R.drawable.ic_widget_play
        val prev = icon.drawable
        val next = getDrawable(resId)
        if (animate && prev != null && next != null) {
            val from = (prev as? TransitionDrawable)?.getDrawable(1) ?: prev
            val td = TransitionDrawable(arrayOf(from, next))
            td.isCrossFadeEnabled = true
            icon.setImageDrawable(td)
            td.startTransition(170)
        } else {
            icon.setImageResource(resId)
        }
        if (!animate) return
        icon.animate().cancel()
        icon.scaleX = 1f
        icon.scaleY = 1f
        icon.animate()
            .scaleX(PLAY_POP_SCALE).scaleY(PLAY_POP_SCALE)
            .setDuration(PLAY_POP_MS / 2)
            .withEndAction {
                icon.animate().scaleX(1f).scaleY(1f).setDuration(PLAY_POP_MS / 2).start()
            }
            .start()
    }

    private fun dpToPx(dp: Float): Int = (dp * resources.displayMetrics.density).roundToInt()

    private fun pillBody(root: View): View? = root.findViewById<View>(R.id.island_pill_body)

    private fun pillBars(root: View): List<View?> = listOf(
        root.findViewById<View>(R.id.island_wave_bar_1),
        root.findViewById<View>(R.id.island_wave_bar_2),
        root.findViewById<View>(R.id.island_wave_bar_3),
    )

    private fun setIdleBars(root: View) {
        pillBars(root).forEachIndexed { i, bar ->
            bar?.scaleY = WAVE_IDLE_SCALES[i]
        }
    }

    private fun startOrStopWaveBars(isPlaying: Boolean) {
        val root = pillView ?: return
        if (isPlaying) {
            if (waveBarsRunning) return
            waveBarsRunning = true
            pillBars(root).forEachIndexed { i, bar ->
                if (bar != null) runBar(i, bar, WAVE_IDLE_SCALES[i])
            }
            startThumbPulse(root)
        } else {
            stopWaveBars()
        }
    }

    private fun runBar(index: Int, bar: View, from: Float) {
        if (!waveBarsRunning) return
        val to = WAVE_MIN_SCALE + Random.nextFloat() * (WAVE_MAX_SCALE - WAVE_MIN_SCALE)
        val anim = ValueAnimator.ofFloat(from, to).apply {
            duration = Random.nextLong(WAVE_ANIM_MIN_MS, WAVE_ANIM_MAX_MS + 1)
            interpolator = AccelerateDecelerateInterpolator()
            addUpdateListener { bar.scaleY = it.animatedValue as Float }
            addListener(object : AnimatorListenerAdapter() {
                private var cancelled = false
                override fun onAnimationCancel(animation: Animator) { cancelled = true }
                override fun onAnimationEnd(animation: Animator) {
                    if (!cancelled) runBar(index, bar, to)
                }
            })
        }
        barAnimators[index] = anim
        anim.start()
    }

    private fun startThumbPulse(pillRoot: View) {
        thumbPulseAnimator?.cancel()
        val thumb = pillRoot.findViewById<ImageView>(R.id.island_pill_artwork) ?: return
        thumb.scaleX = 1f
        thumb.scaleY = 1f
        thumbPulseAnimator = ValueAnimator.ofFloat(1f, 1.05f).apply {
            duration = 1000L
            repeatMode = ValueAnimator.REVERSE
            repeatCount = ValueAnimator.INFINITE
            interpolator = AccelerateDecelerateInterpolator()
            addUpdateListener {
                val s = it.animatedValue as Float
                thumb.scaleX = s
                thumb.scaleY = s
            }
            start()
        }
    }

    private fun stopWaveBars() {
        waveBarsRunning = false
        for (i in barAnimators.indices) {
            barAnimators[i]?.cancel()
            barAnimators[i] = null
        }
        thumbPulseAnimator?.cancel()
        thumbPulseAnimator = null
        val root = pillView ?: return
        root.findViewById<ImageView>(R.id.island_pill_artwork)?.apply { scaleX = 1f; scaleY = 1f }
        setIdleBars(root)
    }

    private fun clipCircle(v: View) {
        v.outlineProvider = object : ViewOutlineProvider() {
            override fun getOutline(view: View, outline: Outline) {
                outline.setOval(0, 0, view.width, view.height)
            }
        }
        v.clipToOutline = true
    }

    private fun clipRounded(v: View, radiusDp: Float) {
        val r = dpToPx(radiusDp).toFloat()
        v.outlineProvider = object : ViewOutlineProvider() {
            override fun getOutline(view: View, outline: Outline) {
                outline.setRoundRect(0, 0, view.width, view.height, r)
            }
        }
        v.clipToOutline = true
    }

    private fun setForegroundCompat(v: View, resId: Int?) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        v.foreground = if (resId == null) null else getDrawable(resId)
    }

    private fun computeUpNext(player: Player): List<UpNext> {
        val none = UpNext(false, null, -1, -1)
        val out = ArrayList<UpNext>(UP_NEXT_COUNT)

        if (player.shuffleModeEnabled) {
            val tl = player.currentTimeline
            var w = player.currentMediaItemIndex
            for (i in 0 until UP_NEXT_COUNT) {
                w = if (w == C.INDEX_UNSET || tl.isEmpty) C.INDEX_UNSET
                else tl.getNextWindowIndex(w, Player.REPEAT_MODE_OFF, true)
                if (w == C.INDEX_UNSET || w >= player.mediaItemCount) {
                    out.add(none)
                } else {
                    val md = player.getMediaItemAt(w).mediaMetadata
                    out.add(
                        UpNext(
                            true, md.artworkUri?.toString(), -1, w,
                            md.title?.toString().orEmpty(), md.artist?.toString().orEmpty(),
                        )
                    )
                }
            }
            return out
        }

        val engine = AurumMediaSessionService.sharedEngine
        val queue = engine?.currentQueue().orEmpty()
        val base = (engine?.currentSongIndex() ?: player.currentMediaItemIndex) + 1
        for (i in 0 until UP_NEXT_COUNT) {
            val idx = base + i
            if (queue.isNotEmpty()) {
                val song = queue.getOrNull(idx)
                out.add(
                    if (song != null) UpNext(
                        true, song.artworkUrl.takeIf { it.isNotEmpty() }, idx, -1,
                        song.title, song.artist,
                    )
                    else none
                )
            } else if (idx < player.mediaItemCount) {
                val md = player.getMediaItemAt(idx).mediaMetadata
                out.add(
                    UpNext(
                        true, md.artworkUri?.toString(), -1, idx,
                        md.title?.toString().orEmpty(), md.artist?.toString().orEmpty(),
                    )
                )
            } else {
                out.add(none)
            }
        }
        return out
    }

    private fun thumbIds() = listOf(
        R.id.island_queue_thumb_1,
        R.id.island_queue_thumb_2,
        R.id.island_queue_thumb_3,
        R.id.island_queue_thumb_4,
    )

    private fun upRowIds() = listOf(
        R.id.island_upnext_row_1,
        R.id.island_upnext_row_2,
        R.id.island_upnext_row_3,
        R.id.island_upnext_row_4,
    )

    private fun upTitleIds() = listOf(
        R.id.island_upnext_title_1,
        R.id.island_upnext_title_2,
        R.id.island_upnext_title_3,
        R.id.island_upnext_title_4,
    )

    private fun upArtistIds() = listOf(
        R.id.island_upnext_artist_1,
        R.id.island_upnext_artist_2,
        R.id.island_upnext_artist_3,
        R.id.island_upnext_artist_4,
    )

    private fun updateQueueThumbnails(player: Player) {
        val view = expandedView ?: return
        val slots = computeUpNext(player)
        upNextSlots = slots
        val any = slots.firstOrNull()?.exists == true
        val vis = if (any) View.VISIBLE else View.GONE
        view.findViewById<View>(R.id.island_upnext_divider)?.visibility = vis
        view.findViewById<View>(R.id.island_upnext_header)?.visibility = vis
        view.findViewById<View>(R.id.island_expanded_queue_row)?.visibility = vis
        if (!any) return
        val limit = if (upNextExpanded) UP_NEXT_COUNT else 1
        for (i in 0 until limit) bindUpNextRow(view, i, slots[i])
    }

    private fun bindUpNextRow(view: View, i: Int, slot: UpNext) {
        val row = view.findViewById<View>(upRowIds()[i]) ?: return
        row.visibility = if (slot.exists) View.VISIBLE else View.GONE
        row.isClickable = slot.exists
        setTextIfChanged(view.findViewById<TextView>(upTitleIds()[i]), slot.title)
        setTextIfChanged(view.findViewById<TextView>(upArtistIds()[i]), slot.artist)
        view.findViewById<ImageView>(thumbIds()[i])?.let { bindThumb(it, slot) }
    }

    private fun toggleUpNext(view: View) {
        if (!entranceDone || !isExpanded) return
        val more = view.findViewById<View>(R.id.island_upnext_more) ?: return
        upNextExpanded = !upNextExpanded
        val chevron = view.findViewById<View>(R.id.island_upnext_chevron)
        chevron?.animate()?.cancel()
        chevron?.animate()?.rotation(if (upNextExpanded) 180f else 0f)?.setDuration(240L)?.start()
        if (upNextExpanded) {
            AurumMediaSessionService.sharedEngine?.player?.let { updateQueueThumbnails(it) }
        }
        animateUpNextHeight(view, more, upNextExpanded)
        tick(view)
        scheduleAutoCollapse()
    }

    /**
     * Opens/closes the extra Up next rows. The window is resized once; the visible
     * card edge is animated through the clip outline, so no per-frame window relayouts.
     */
    private fun animateUpNextHeight(view: View, more: View, show: Boolean) {
        val extra = dpToPx(EXTRA_BOTTOM_DP)
        val running = moreAnimator?.isRunning == true
        val startBottom = if (running) listBottom else (view.height - extra).toFloat()
        moreAnimator?.cancel()
        val parentW = (more.parent as? View)?.width ?: 0
        if (parentW <= 0) {
            more.visibility = if (show) View.VISIBLE else View.GONE
            return
        }
        more.measure(
            View.MeasureSpec.makeMeasureSpec(parentW, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED),
        )
        val full = more.measuredHeight
        val shownNow = more.visibility == View.VISIBLE && more.height > 0
        val baseBottom = (view.height - extra).toFloat() - (if (shownNow) more.height else 0)
        val endBottom = if (show) baseBottom + full else baseBottom

        val r = dpToPx(CARD_RADIUS_DP).toFloat()
        listBottom = startBottom
        view.outlineProvider = object : ViewOutlineProvider() {
            override fun getOutline(v: View, outline: Outline) {
                outline.setRoundRect(0, 0, v.width, max(1, listBottom.roundToInt()), r)
            }
        }
        view.clipToOutline = true
        view.invalidateOutline()

        more.animate().cancel()
        if (show) {
            more.alpha = 0f
            more.visibility = View.VISIBLE
        }
        more.animate()
            .alpha(if (show) 1f else 0f)
            .setStartDelay(if (show) 60L else 0L)
            .setDuration(if (show) 260L else 150L)
            .start()

        moreAnimator = ValueAnimator.ofFloat(startBottom, endBottom).apply {
            duration = 320L
            interpolator = expandInterpolator
            addUpdateListener {
                listBottom = it.animatedValue as Float
                view.invalidateOutline()
            }
            addListener(object : AnimatorListenerAdapter() {
                private var cancelled = false
                override fun onAnimationCancel(animation: Animator) { cancelled = true }
                override fun onAnimationEnd(animation: Animator) {
                    if (cancelled) return
                    if (show) {
                        installRestOutline(view)
                    } else {
                        more.visibility = View.GONE
                        // keep the animated edge until the window has shrunk, then go back to the rest outline
                        view.addOnLayoutChangeListener(object : View.OnLayoutChangeListener {
                            override fun onLayoutChange(
                                v: View, l: Int, t: Int, r2: Int, b: Int,
                                ol: Int, ot: Int, or2: Int, ob: Int,
                            ) {
                                v.removeOnLayoutChangeListener(this)
                                if (expandedView === v && !(cardAnimator?.isRunning ?: false)) installRestOutline(v)
                            }
                        })
                    }
                }
            })
            start()
        }
    }

    private fun bindThumb(iv: ImageView, slot: UpNext) {
        if (!slot.exists) {
            iv.tag = null
            iv.setImageDrawable(null)
            iv.setBackgroundResource(R.drawable.island_thumb_placeholder)
            return
        }
        val url = slot.artUrl
        if (url.isNullOrEmpty()) {
            iv.tag = null
            iv.setImageDrawable(null)
            iv.setBackgroundResource(R.drawable.island_thumb_placeholder)
            return
        }
        val size = if (thumbSizePx > 0) thumbSizePx else dpToPx(40f)
        val key = "$url@$size"
        if (iv.tag == key && iv.drawable != null) return
        iv.tag = key
        val cached = thumbCache.get(key)
        if (cached != null && !cached.isRecycled) {
            iv.background = null
            iv.setImageBitmap(cached)
            return
        }
        iv.setImageDrawable(null)
        iv.setBackgroundResource(R.drawable.island_thumb_placeholder)
        loadThumb(key, url, size)
    }

    private fun loadThumb(key: String, url: String, size: Int) {
        if (key in thumbFailed || key in thumbLoading) return
        thumbLoading.add(key)
        scope.launch {
            val bmp = withContext(Dispatchers.IO) { downloadBitmap(url, size) }
            thumbLoading.remove(key)
            if (bmp == null) {
                thumbFailed.add(key)
                return@launch
            }
            thumbCache.put(key, bmp)
            val view = expandedView ?: return@launch
            for (id in thumbIds()) {
                val iv = view.findViewById<ImageView>(id) ?: continue
                if (iv.tag == key) {
                    iv.background = null
                    iv.setImageBitmap(bmp)
                }
            }
        }
    }

    private fun onUpNextTapped(slot: Int) {
        val item = upNextSlots.getOrNull(slot) ?: return
        if (!item.exists) return
        val engine = AurumMediaSessionService.sharedEngine ?: return
        if (item.queueIndex >= 0) {
            scope.launch {
                try {
                    engine.skipToQueueItemAwaitable(item.queueIndex)
                } catch (e: Throwable) {
                    Log.w(TAG, "skipToQueueItem failed: ${e.message}")
                }
            }
        } else if (item.window >= 0) {
            val p = engine.player
            if (item.window < p.mediaItemCount) {
                p.seekTo(item.window, 0L)
                p.play()
            }
        }
        scope.launch {
            delay(350)
            refreshFromPlayer()
            delay(800)
            refreshFromPlayer()
        }
        scheduleAutoCollapse()
    }

    @Suppress("UNUSED_PARAMETER")
    private fun sizeQueueThumbs(view: View, cardWidthPx: Int) {
        thumbSizePx = dpToPx(40f)
        for (id in thumbIds()) {
            view.findViewById<ImageView>(id)?.let { clipRounded(it, 8f) }
        }
    }

    private fun setArt(iv: ImageView, bmp: Bitmap, fade: Boolean) {
        iv.background = null
        val next = BitmapDrawable(resources, bmp)
        val prev = iv.drawable
        if (fade && prev != null) {
            val from = (prev as? TransitionDrawable)?.getDrawable(1) ?: prev
            val td = TransitionDrawable(arrayOf(from, next))
            td.isCrossFadeEnabled = true
            iv.setImageDrawable(td)
            td.startTransition(320)
        } else {
            iv.setImageDrawable(next)
        }
    }

    private fun applyArtworkTo(view: View, fade: Boolean = false) {
        val bmp = lastArtworkBitmap ?: return
        view.findViewById<ImageView>(R.id.island_pill_artwork)?.let { setArt(it, bmp, fade) }
        view.findViewById<ImageView>(R.id.island_expanded_artwork)?.let { setArt(it, bmp, fade) }
    }

    private fun loadArtwork(urlString: String?) {
        artworkJob?.cancel()
        if (urlString.isNullOrEmpty()) {
            lastArtworkBitmap = null
            pillView?.findViewById<ImageView>(R.id.island_pill_artwork)?.apply {
                setImageDrawable(null)
                setBackgroundResource(R.drawable.island_art_circle_placeholder)
            }
            expandedView?.findViewById<ImageView>(R.id.island_expanded_artwork)?.apply {
                setImageDrawable(null)
                setBackgroundResource(R.drawable.island_thumb_placeholder)
            }
            return
        }
        artworkJob = scope.launch {
            val bmp = withContext(Dispatchers.IO) { downloadBitmap(urlString, 360) }
            if (bmp == null) {
                artworkFailedAt[urlString] = android.os.SystemClock.elapsedRealtime()
                if (lastArtworkUrl == urlString) lastArtworkUrl = null
                return@launch
            }
            artworkFailedAt.remove(urlString)
            if (urlString != lastArtworkUrl) return@launch
            lastArtworkBitmap = bmp
            pillView?.let { applyArtworkTo(it, fade = true) }
            expandedView?.let { applyArtworkTo(it, fade = true) }
            tintExpandedBackground(bmp)
        }
    }

    private fun downloadBitmap(urlString: String, targetPx: Int): Bitmap? {
        return try {
            val uri = Uri.parse(urlString)
            val bytes = if (uri.scheme == "content") {
                contentResolver.openInputStream(uri)?.use { it.readBytes() }
            } else {
                ArtworkBytesCache.fetch(urlString, 6_000, 8_000)
            } ?: return null
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
            val shortSide = min(bounds.outWidth, bounds.outHeight)
            var sample = 1
            while (shortSide / (sample * 2) >= targetPx) sample *= 2
            val opts = BitmapFactory.Options().apply { inSampleSize = sample }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
        } catch (e: Throwable) {
            Log.w(TAG, "downloadBitmap failed: ${e.message}")
            null
        }
    }

    private fun applyPillCustomization(root: View, params: WindowManager.LayoutParams, s: IslandPrefs) {
        currentAccent = s.accentColor
        val m = resources.displayMetrics
        val pw = dpToPx(s.widthDp)
        val ph = dpToPx(s.heightDp)
        val hx = dpToPx(PILL_HIT_X_DP)
        val hb = dpToPx(PILL_HIT_BOTTOM_DP)
        val maxX = ((m.widthPixels - pw) / 2).coerceAtLeast(0)

        pillW = pw
        pillH = ph
        params.gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
        params.x = dpToPx(s.xDp).coerceIn(-maxX, maxX)
        params.y = dpToPx(s.yDp).coerceIn(0, (m.heightPixels - ph).coerceAtLeast(0))
        params.width = pw + hx * 2
        params.height = ph + hb

        pillBody(root)?.let { body ->
            val lp = (body.layoutParams as? FrameLayout.LayoutParams) ?: FrameLayout.LayoutParams(pw, ph)
            val changed = lp.width != pw || lp.height != ph
            lp.width = pw
            lp.height = ph
            lp.gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
            if (changed || body.layoutParams == null) body.layoutParams = lp

            val slot = dpToPx((s.heightDp - 8f).coerceIn(22f, 44f))
            val inset = ((ph - slot) / 2).coerceAtLeast(dpToPx(3f))
            body.setPadding(inset, 0, inset, 0)
            (body.background?.mutate() as? GradientDrawable)?.cornerRadius = ph / 2f
            resizeSquare(root.findViewById<View>(R.id.island_pill_artwork), slot)
            resizeSquare(root.findViewById<View>(R.id.island_pill_wave_slot), slot)
        }

        pillBars(root).forEach { bar ->
            (bar?.background?.mutate() as? GradientDrawable)?.setColor(s.accentColor)
        }
        root.scaleX = 1f
        root.scaleY = 1f
    }

    private fun resizeSquare(v: View?, sizePx: Int) {
        if (v == null) return
        val lp = v.layoutParams ?: return
        if (lp.width != sizePx || lp.height != sizePx) {
            lp.width = sizePx
            lp.height = sizePx
            v.layoutParams = lp
        }
    }

    private fun applyCardCustomization(root: View, params: WindowManager.LayoutParams, s: IslandPrefs) {
        currentAccent = s.accentColor
        val metrics = resources.displayMetrics
        params.gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
        params.x = 0
        params.y = dpToPx(s.yDp)
            .coerceIn(0, (metrics.heightPixels - dpToPx(380f)).coerceAtLeast(0))
        tintBackground(root.background, s.accentColor)

        val accent = s.accentColor
        root.findViewById<SeekBar>(R.id.island_expanded_seekbar)?.let {
            it.progressTintList = ColorStateList.valueOf(accent)
        }
        updateShuffleIcon(root, AurumMediaSessionService.sharedEngine?.player?.shuffleModeEnabled == true)
        updateLikeIcon(root)
    }

    private fun tintBackground(bg: android.graphics.drawable.Drawable?, accent: Int) {
        val gd = bg?.mutate() as? GradientDrawable ?: return
        gd.setStroke(0, Color.TRANSPARENT)
    }

    private fun setCardColors(bg: GradientDrawable, base: Int) {
        bg.orientation = GradientDrawable.Orientation.TOP_BOTTOM
        bg.setColors(
            intArrayOf(
                ColorUtils.blendARGB(base, Color.BLACK, 0.28f),
                base,
                ColorUtils.blendARGB(base, Color.BLACK, 0.62f),
            )
        )
    }

    private fun smooth(x: Float): Float {
        val c = x.coerceIn(0f, 1f)
        return c * c * (3f - 2f * c)
    }

    /** Deep, saturated version of the artwork color (keeps hue, fixes lightness). */
    private fun richTint(swatch: Int): Int {
        val hsl = FloatArray(3)
        ColorUtils.colorToHSL(swatch, hsl)
        if (hsl[1] > 0.12f) {
            hsl[1] = hsl[1].coerceIn(0.40f, 0.75f)
            hsl[2] = hsl[2].coerceIn(0.21f, 0.30f)
        } else {
            hsl[2] = hsl[2].coerceIn(0.14f, 0.22f)
        }
        return ColorUtils.HSLToColor(hsl)
    }

    private suspend fun tintExpandedBackground(bitmap: Bitmap) {
        val swatchColor = withContext(Dispatchers.Default) {
            val palette = Palette.from(bitmap).generate()
            (palette.vibrantSwatch ?: palette.mutedSwatch ?: palette.dominantSwatch)?.rgb
        } ?: return
        val tinted = richTint(swatchColor)
        val fromColor = currentExpandedTint
        currentExpandedTint = tinted
        val view = expandedView ?: return
        if (cardAnimator?.isRunning == true) return
        val bg = view.background?.mutate() as? GradientDrawable ?: return
        tintAnimator?.cancel()
        tintAnimator = ValueAnimator.ofArgb(fromColor, tinted).apply {
            duration = 480L
            interpolator = DecelerateInterpolator()
            addUpdateListener { anim ->
                if (!view.isAttachedToWindow) { cancel(); return@addUpdateListener }
                setCardColors(bg, anim.animatedValue as Int)
            }
            start()
        }
    }

    private fun overlayType(): Int =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        else
            @Suppress("DEPRECATION") WindowManager.LayoutParams.TYPE_PHONE

    private fun baseParams(extraFlags: Int = 0): WindowManager.LayoutParams {
        val p = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            overlayType(),
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS or
                extraFlags,
            PixelFormat.TRANSLUCENT,
        )
        p.title = "AurumIsland"
        p.windowAnimations = R.style.AurumIslandWindowAnim
        p.gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            p.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
            p.setFitInsetsTypes(0)
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            p.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
        return p
    }

    private fun attachPressScale(v: View, pressed: Float = 0.92f) {
        v.setOnTouchListener { view, e ->
            if (view.isClickable) {
                when (e.actionMasked) {
                    MotionEvent.ACTION_DOWN ->
                        view.animate().scaleX(pressed).scaleY(pressed).setDuration(80L).start()
                    MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL ->
                        view.animate().scaleX(1f).scaleY(1f).setDuration(140L).start()
                }
            }
            false
        }
    }

    private fun attachPillTouch(root: View, params: WindowManager.LayoutParams) {
        val tapSlop = dpToPx(TAP_SLOP_DP)
        val swipeDist = dpToPx(SWIPE_EXPAND_DP)
        val magnetIn = dpToPx(MAGNET_IN_DP)
        val magnetOut = dpToPx(MAGNET_OUT_DP)

        var downX = 0f
        var downY = 0f
        var lastX = 0f
        var lastY = 0f
        var anchorX = 0f
        var anchorY = 0f
        var startX = 0
        var startY = 0
        var downTime = 0L
        var dragging = false
        var handled = false
        var wandered = false
        var snappedX = false
        var snappedY = false
        var pressJob: Job? = null

        fun releaseScale() {
            pillBody(root)?.animate()?.scaleX(1f)?.scaleY(1f)?.setDuration(140L)?.start()
        }

        fun dragTo() {
            val m = resources.displayMetrics
            val maxX = ((m.widthPixels - pillW) / 2).coerceAtLeast(0)
            var nx = (startX + (lastX - anchorX).toInt()).coerceIn(-maxX, maxX)
            var ny = (startY + (lastY - anchorY).toInt()).coerceIn(0, (m.heightPixels - pillH).coerceAtLeast(0))

            val cam = findCameraCutout()
            val targetX = if (cam != null) (cam.exactCenterX() - m.widthPixels / 2f).roundToInt() else 0
            val nowX = abs(nx - targetX) < (if (snappedX) magnetOut else magnetIn)
            if (nowX) nx = targetX
            var nowY = false
            if (cam != null) {
                val targetY = max(0, (cam.exactCenterY() - pillH / 2f).roundToInt())
                nowY = abs(ny - targetY) < (if (snappedY) magnetOut else magnetIn)
                if (nowY) ny = targetY
            }
            if ((nowX && !snappedX) || (nowY && !snappedY)) {
                root.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
            }
            snappedX = nowX
            snappedY = nowY

            params.x = nx
            params.y = ny
            try { windowManager.updateViewLayout(root, params) } catch (_: Throwable) {}
        }

        fun finishDrag() {
            val locked = findCameraCutout() != null && snappedX && snappedY
            savePosition(params.x, params.y, locked)
        }

        root.setOnTouchListener { v, e ->
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downX = e.rawX
                    downY = e.rawY
                    lastX = downX
                    lastY = downY
                    startX = params.x
                    startY = params.y
                    downTime = e.eventTime
                    dragging = false
                    handled = false
                    wandered = false
                    snappedX = false
                    snappedY = false
                    pillBody(v)?.animate()?.scaleX(0.95f)?.scaleY(0.95f)?.setDuration(90L)?.start()
                    pressJob?.cancel()
                    pressJob = scope.launch {
                        delay(LONG_PRESS_MS)
                        if (!handled && !wandered) {
                            dragging = true
                            autoCollapseJob?.cancel()
                            startX = params.x
                            startY = params.y
                            anchorX = lastX
                            anchorY = lastY
                            v.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
                            pillBody(v)?.animate()?.scaleX(1.06f)?.scaleY(1.06f)?.setDuration(140L)?.start()
                        }
                    }
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    lastX = e.rawX
                    lastY = e.rawY
                    if (dragging) {
                        dragTo()
                    } else if (!handled) {
                        val dx = lastX - downX
                        val dy = lastY - downY
                        if (dy > swipeDist && dy > abs(dx)) {
                            handled = true
                            pressJob?.cancel()
                            releaseScale()
                            expand()
                        } else if (abs(dx) > tapSlop || abs(dy) > tapSlop) {
                            wandered = true
                            pressJob?.cancel()
                        }
                    }
                    true
                }
                MotionEvent.ACTION_UP -> {
                    pressJob?.cancel()
                    releaseScale()
                    if (dragging) {
                        finishDrag()
                    } else if (!handled && !wandered) {
                        handled = true
                        expand()
                    }
                    dragging = false
                    true
                }
                MotionEvent.ACTION_CANCEL -> {
                    pressJob?.cancel()
                    releaseScale()
                    if (dragging) {
                        finishDrag()
                    } else if (!handled && !wandered && e.eventTime - downTime < 700L) {
                        handled = true
                        expand()
                    }
                    dragging = false
                    true
                }
                else -> false
            }
        }
    }

    private fun addPillView(startHidden: Boolean = false) {
        if (pillView != null) return
        val view = LayoutInflater.from(this).inflate(R.layout.island_pill, null)
        if (startHidden) view.alpha = 0f
        val snapshot = readPrefs()
        val params = baseParams()
        applyPillCustomization(view, params, snapshot)
        setIdleBars(view)
        view.findViewById<ImageView>(R.id.island_pill_artwork)?.let {
            clipCircle(it)
            attachPillRing(it)
        }
        applyArtworkTo(view)

        view.setOnClickListener { expand() }
        attachPillTouch(view, params)

        try {
            windowManager.addView(view, params)
            pillView = view
            view.isHapticFeedbackEnabled = true
            if (hiddenForForeground) view.visibility = View.GONE
            if (cachedCutout == null) {
                for (delayMs in longArrayOf(200L, 700L)) {
                    view.postDelayed({
                        if (pillView === view && cachedCutout == null && findCameraCutout() != null) {
                            reapplyCustomization()
                        }
                    }, delayMs)
                }
            }
        } catch (e: Throwable) {
            Log.e(TAG, "addPillView failed: ${e.message}", e)
        }
    }

    private fun removePillView() {
        stopWaveBars()
        removeWindowSafely(pillView)
        pillView = null
    }

    private fun addExpandedView() {
        if (expandedView != null) return
        val view = LayoutInflater.from(this).inflate(R.layout.island_expanded, null)
        val snapshot = readPrefs()

        val params = baseParams(extraFlags = WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH)
        val cardWidth = min(
            dpToPx(CARD_MAX_WIDTH_DP),
            resources.displayMetrics.widthPixels - dpToPx(CARD_SIDE_MARGIN_DP * 2),
        )
        params.width = cardWidth
        applyCardCustomization(view, params, snapshot)

        val basePad = dpToPx(CARD_BASE_TOP_PAD_DP)
        val cam = findCameraCutout()
        val topPad = if (cam != null && params.y < cam.bottom) {
            max(basePad, cam.bottom - params.y + dpToPx(10f))
        } else {
            basePad
        }
        view.setPadding(
            view.paddingLeft, topPad, view.paddingRight,
            view.paddingBottom + dpToPx(EXTRA_BOTTOM_DP),
        )

        sizeQueueThumbs(view, cardWidth)
        view.findViewById<ImageView>(R.id.island_expanded_artwork)?.let {
            clipRounded(it, ART_RADIUS_DP)
            setForegroundCompat(it, R.drawable.island_art_fg)
        }
        wireExpandedControls(view)
        applyArtworkTo(view)
        (view.background?.mutate() as? GradientDrawable)?.let { setCardColors(it, currentExpandedTint) }

        try {
            windowManager.addView(view, params)
            expandedView = view
            view.isHapticFeedbackEnabled = true
        } catch (e: Throwable) {
            Log.e(TAG, "addExpandedView failed: ${e.message}", e)
        }
    }

    private fun removeExpandedView() {
        removeWindowSafely(expandedView)
        expandedView = null
    }

    private fun wireExpandedControls(view: View) {
        val engine = { AurumMediaSessionService.sharedEngine }

        view.findViewById<ImageView>(R.id.island_expanded_play_pause)?.let { btn ->
            btn.isHapticFeedbackEnabled = true
            attachPressScale(btn, 0.94f)
            btn.setOnClickListener {
                val e = engine() ?: return@setOnClickListener
                val nowPlaying = !e.player.isPlaying
                if (nowPlaying) e.play() else e.pause()
                setPlayPauseState(view, nowPlaying, animate = true)
                tick(btn)
                scheduleAutoCollapse()
            }
        }
        view.findViewById<ImageView>(R.id.island_expanded_next)?.let { b ->
            attachPressScale(b)
            b.setOnClickListener {
                engine()?.skipToNext()
                tick(b)
                scheduleAutoCollapse()
            }
        }
        view.findViewById<ImageView>(R.id.island_expanded_prev)?.let { b ->
            attachPressScale(b)
            b.setOnClickListener {
                engine()?.skipToPrevious()
                tick(b)
                scheduleAutoCollapse()
            }
        }
        view.findViewById<ImageView>(R.id.island_expanded_route_icon)?.let { b ->
            b.contentDescription = getString(R.string.island_audio_output)
            attachPressScale(b)
            b.setOnClickListener {
                tick(b)
                if (openOutputSwitcher()) collapse() else scheduleAutoCollapse()
            }
        }
        view.findViewById<ImageView>(R.id.island_expanded_shuffle)?.let { b ->
            attachPressScale(b)
            b.setOnClickListener {
                val e = engine() ?: return@setOnClickListener
                val target = !e.player.shuffleModeEnabled
                e.setShuffleMode(target)
                updateShuffleIcon(view, target)
                updateQueueThumbnails(e.player)
                tick(b)
                scheduleAutoCollapse()
            }
        }
        view.findViewById<ImageView>(R.id.island_expanded_like)?.let { likeBtn ->
            likeBtn.isHapticFeedbackEnabled = true
            attachPressScale(likeBtn)
            likeBtn.setOnClickListener {
                val e = engine() ?: return@setOnClickListener
                val target = !e.isCurrentSongLiked()
                e.triggerLikeToggle()
                setLikeIcon(view, target, animate = true)
                tick(likeBtn)
                scheduleAutoCollapse()
                likeSyncJob?.cancel()
                likeSyncJob = scope.launch {
                    delay(1_500)
                    expandedView?.let { updateLikeIcon(it) }
                }
            }
        }

        for ((i, id) in upRowIds().withIndex()) {
            view.findViewById<View>(id)?.setOnClickListener { row ->
                tick(row)
                onUpNextTapped(i)
            }
        }
        view.findViewById<View>(R.id.island_upnext_header)?.setOnClickListener { toggleUpNext(view) }

        view.findViewById<SeekBar>(R.id.island_expanded_seekbar)?.setOnSeekBarChangeListener(
            object : SeekBar.OnSeekBarChangeListener {
                override fun onStartTrackingTouch(seekBar: SeekBar) {
                    isUserScrubbing = true
                    autoCollapseJob?.cancel()
                    animateSeekThumb(seekBar, true)
                }
                override fun onProgressChanged(seekBar: SeekBar, progress: Int, fromUser: Boolean) {
                    if (!fromUser) return
                    val player = engine()?.player ?: return
                    val duration = player.duration.takeIf { it > 0 } ?: return
                    val targetMs = (duration * (progress / 1000.0)).toLong()
                    setTextIfChanged(view.findViewById<TextView>(R.id.island_expanded_position), formatMs(targetMs))
                }
                override fun onStopTrackingTouch(seekBar: SeekBar) {
                    val player = engine()?.player
                    val duration = player?.duration?.takeIf { it > 0 }
                    if (player != null && duration != null) {
                        player.seekTo((duration * (seekBar.progress / 1000.0)).toLong())
                    }
                    isUserScrubbing = false
                    animateSeekThumb(seekBar, false)
                    scheduleAutoCollapse()
                }
            }
        )
        view.findViewById<SeekBar>(R.id.island_expanded_seekbar)?.let { setSeekThumbAlpha(it, 0) }

        val slop = dpToPx(8f)
        var downY = 0f
        var downTime = 0L
        var dragging = false
        var tracker: VelocityTracker? = null
        view.setOnTouchListener { v, e ->
            when (e.actionMasked) {
                MotionEvent.ACTION_OUTSIDE -> {
                    collapse()
                    true
                }
                MotionEvent.ACTION_DOWN -> {
                    downY = e.rawY
                    downTime = e.eventTime
                    dragging = false
                    tracker?.recycle()
                    tracker = VelocityTracker.obtain().also { it.addMovement(e) }
                    autoCollapseJob?.cancel()
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    tracker?.addMovement(e)
                    val up = downY - e.rawY
                    if (!dragging && up > slop && entranceDone && isExpanded) {
                        dragging = true
                        beginDrag(v)
                    }
                    if (dragging) dragCard(v, up)
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    tracker?.addMovement(e)
                    tracker?.computeCurrentVelocity(1000)
                    val vy = tracker?.yVelocity ?: 0f
                    tracker?.recycle()
                    tracker = null
                    val up = downY - e.rawY
                    if (dragging) {
                        dragging = false
                        endDrag(v, up, vy)
                    } else if (e.actionMasked == MotionEvent.ACTION_UP &&
                        e.eventTime - downTime < 350L && abs(up) < slop
                    ) {
                        collapse()
                    } else {
                        scheduleAutoCollapse()
                    }
                    true
                }
                else -> false
            }
        }
    }

    private fun tick(view: View) {
        view.performHapticFeedback(HapticFeedbackConstants.CONTEXT_CLICK)
    }

    private fun lerp(a: Float, b: Float, t: Float): Float = a + (b - a) * t

    private fun buildSpec(w: Int, h: Int, pillOffsetX: Int): MorphSpec {
        val cardH = (h - dpToPx(EXTRA_BOTTOM_DP)).coerceAtLeast(1)
        val ph = if (pillH > 0) pillH else dpToPx(DEFAULT_HEIGHT_DP)
        return MorphSpec(
            pillRect = pillRectInCard(w, cardH, pillOffsetX),
            cardRect = RectF(0f, 0f, w.toFloat(), cardH.toFloat()),
            pillRadius = min(ph, cardH) / 2f,
            cardRadius = dpToPx(CARD_RADIUS_DP).toFloat(),
        )
    }

    private fun applyMorph(view: View, m: Morph, spec: MorphSpec, gW: Float, gH: Float) {
        m.l = lerp(spec.pillRect.left, spec.cardRect.left, gW)
        m.t = lerp(spec.pillRect.top, spec.cardRect.top, gW)
        m.r = lerp(spec.pillRect.right, spec.cardRect.right, gW)
        m.b = min(lerp(spec.pillRect.bottom, spec.cardRect.bottom, gH), view.height.toFloat())
        m.rad = lerp(spec.pillRadius, spec.cardRadius, gW)
        view.invalidateOutline()
    }

    private fun installMorphOutline(view: View, m: Morph) {
        view.outlineProvider = object : ViewOutlineProvider() {
            override fun getOutline(v: View, outline: Outline) {
                outline.setRoundRect(m.l.roundToInt(), m.t.roundToInt(), m.r.roundToInt(), m.b.roundToInt(), m.rad)
            }
        }
        view.clipToOutline = true
    }

    /**
     * Width follows [timing]; height follows [heightTiming] (spring, may overshoot a
     * little into the transparent strip kept below the card). Colors fade to the
     * pill's black only when the card is already pill-sized.
     */
    private fun animateOpenness(
        view: View,
        spec: MorphSpec,
        from: Float,
        to: Float,
        durationMs: Long,
        timing: TimeInterpolator,
        heightTiming: TimeInterpolator? = null,
        onEnd: () -> Unit,
    ) {
        cardAnimator?.cancel()
        tintAnimator?.cancel()
        val closing = to < from
        val fromClosed = !closing && from < 0.5f
        val m = Morph()
        val bg = view.background?.mutate() as? GradientDrawable
        installMorphOutline(view, m)

        var lastBase = 0
        var hasBase = false
        fun render(gW: Float, gH: Float) {
            cardOpenness = gW.coerceIn(0f, 1f)
            applyMorph(view, m, spec, gW, gH)
            if (bg != null) {
                val k = when {
                    closing -> smooth(gW / 0.08f)
                    fromClosed -> smooth(gW / 0.5f)
                    else -> 1f
                }
                val base = ColorUtils.blendARGB(Color.BLACK, currentExpandedTint, k)
                if (!hasBase || base != lastBase) {
                    hasBase = true
                    lastBase = base
                    setCardColors(bg, base)
                }
            }
        }

        render(from, from)
        val a = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = durationMs
            interpolator = LinearInterpolator()
            addUpdateListener { anim ->
                if (!view.isAttachedToWindow) { anim.cancel(); return@addUpdateListener }
                val t = anim.animatedValue as Float
                val gW = from + (to - from) * timing.getInterpolation(t)
                val gH = from + (to - from) * (heightTiming ?: timing).getInterpolation(t)
                render(gW, gH)
            }
            addListener(object : AnimatorListenerAdapter() {
                private var cancelled = false
                override fun onAnimationCancel(animation: Animator) { cancelled = true }
                override fun onAnimationEnd(animation: Animator) {
                    if (cancelled) return
                    render(to, to)
                    onEnd()
                }
            })
        }
        cardAnimator = a
        a.start()
    }

    private fun installRestOutline(view: View) {
        val r = dpToPx(CARD_RADIUS_DP).toFloat()
        val extra = dpToPx(EXTRA_BOTTOM_DP)
        view.outlineProvider = object : ViewOutlineProvider() {
            override fun getOutline(v: View, outline: Outline) {
                outline.setRoundRect(0, 0, v.width, max(1, v.height - extra), r)
            }
        }
        view.clipToOutline = true
        view.invalidateOutline()
    }

    // ---- swipe-up to close: the card follows the finger, then collapses or springs back
    private fun beginDrag(v: View) {
        cardAnimator?.cancel()
        tintAnimator?.cancel()
        if (moreAnimator?.isRunning == true) {
            moreAnimator?.cancel()
            if (!upNextExpanded) v.findViewById<View>(R.id.island_upnext_more)?.visibility = View.GONE
        }
        (v as? ViewGroup)?.let { grp ->
            for (i in 0 until grp.childCount) grp.getChildAt(i).animate().cancel()
        }
        val spec = buildSpec(v.width, v.height, cardPillOffsetX)
        dragRange = max(1f, spec.cardRect.bottom - spec.pillRect.bottom)
        val m = Morph()
        installMorphOutline(v, m)
        dragMorph = m
        cardOpenness = 1f
        applyMorph(v, m, spec, 1f, 1f)
    }

    private fun dragCard(v: View, up: Float) {
        val m = dragMorph ?: return
        val spec = buildSpec(v.width, v.height, cardPillOffsetX)
        val g = (1f - up / dragRange).coerceIn(0.35f, 1f)
        cardOpenness = g
        applyMorph(v, m, spec, g, g)
        val a = smooth((g - 0.55f) / 0.45f)
        (v as? ViewGroup)?.let { grp ->
            for (i in 0 until grp.childCount) grp.getChildAt(i).alpha = a
        }
    }

    private fun endDrag(v: View, up: Float, velocityY: Float) {
        dragMorph = null
        if (up > dragRange * 0.2f || velocityY < -900f) {
            collapse()
            return
        }
        val spec = buildSpec(v.width, v.height, cardPillOffsetX)
        animateOpenness(
            view = v,
            spec = spec,
            from = cardOpenness,
            to = 1f,
            durationMs = 340L,
            timing = expandInterpolator,
            heightTiming = springInterpolator,
        ) { installRestOutline(v) }
        (v as? ViewGroup)?.let { grp ->
            for (i in 0 until grp.childCount) {
                grp.getChildAt(i).animate().alpha(1f).setDuration(180L).start()
            }
        }
        scheduleAutoCollapse()
    }

    private fun staggerIn(root: View) {
        val g = root as? ViewGroup ?: return
        val lift = dpToPx(8f).toFloat()
        for (i in 0 until g.childCount) {
            val c = g.getChildAt(i)
            c.animate().cancel()
            c.alpha = 0f
            c.translationY = lift
            c.animate()
                .alpha(1f).translationY(0f)
                .setStartDelay(90L + i * 28L)
                .setDuration(240L)
                .setInterpolator(DecelerateInterpolator(1.6f))
                .start()
        }
    }

    private fun hideChildren(root: View) {
        val g = root as? ViewGroup ?: return
        val lift = dpToPx(8f).toFloat()
        for (i in 0 until g.childCount) {
            val c = g.getChildAt(i)
            c.animate().cancel()
            c.alpha = 0f
            c.translationY = lift
        }
    }

    private fun showChildrenNow(root: View) {
        val g = root as? ViewGroup ?: return
        for (i in 0 until g.childCount) {
            val c = g.getChildAt(i)
            c.animate().cancel()
            c.alpha = 1f
            c.translationY = 0f
        }
    }

    private fun pillRectInCard(cardW: Int, cardH: Int, pillOffsetX: Int): RectF {
        val pw = (if (pillW > 0) pillW else dpToPx(DEFAULT_WIDTH_DP)).toFloat()
        val ph = (if (pillH > 0) pillH else dpToPx(DEFAULT_HEIGHT_DP)).toFloat()
        val w = min(pw, cardW.toFloat())
        val h = min(ph, cardH.toFloat())
        val left = (cardW / 2f + pillOffsetX - w / 2f).coerceIn(0f, max(0f, cardW - w))
        return RectF(left, 0f, left + w, h)
    }

    private fun expand() {
        if (isExpanded || hiddenForForeground) return
        ensurePlayerListener()
        val outgoingPill = pillView
        val pillParams = outgoingPill?.layoutParams as? WindowManager.LayoutParams
        val pillOffsetX = pillParams?.x ?: 0
        cardPillOffsetX = pillOffsetX
        upNextExpanded = false
        ringTicker?.cancel()
        ringTicker = null

        addExpandedView()
        val ev = expandedView
        if (ev == null) {
            Log.w(TAG, "expand aborted: card view not attached")
            return
        }
        isExpanded = true
        entranceDone = false
        thumbFailed.clear()
        outgoingPill?.let { tick(it) }

        hideChildren(ev)
        ev.viewTreeObserver.addOnPreDrawListener(object : ViewTreeObserver.OnPreDrawListener {
            override fun onPreDraw(): Boolean {
                ev.viewTreeObserver.removeOnPreDrawListener(this)
                if (expandedView !== ev || !isExpanded) return true
                val w = ev.width
                val h = ev.height
                entranceDone = true
                if (w <= 0 || h <= 0) {
                    installRestOutline(ev)
                    showChildrenNow(ev)
                    return true
                }
                animateOpenness(
                    view = ev,
                    spec = buildSpec(w, h, pillOffsetX),
                    from = 0f,
                    to = 1f,
                    durationMs = EXPAND_MS,
                    timing = expandInterpolator,
                    heightTiming = springInterpolator,
                ) { installRestOutline(ev) }
                staggerIn(ev)
                return true
            }
        })
        scope.launch {
            delay(800)
            if (!entranceDone && expandedView === ev) {
                entranceDone = true
                installRestOutline(ev)
                showChildrenNow(ev)
            }
        }

        if (outgoingPill != null) {
            pillView = null
            stopWaveBars()
            dyingViews.add(outgoingPill)
            outgoingPill.animate()
                .alpha(0f)
                .setStartDelay(50L)
                .setDuration(110L)
                .withEndAction {
                    dyingViews.remove(outgoingPill)
                    removeWindowSafely(outgoingPill)
                }
                .start()
        }
        refreshFromPlayer()
        startSeekTicker()
        scheduleAutoCollapse()
    }

    private fun collapse() {
        if (!isExpanded) return
        isExpanded = false
        entranceDone = true
        seekTicker?.cancel()
        autoCollapseJob?.cancel()
        likeSyncJob?.cancel()
        isUserScrubbing = false
        moreAnimator?.cancel()
        dragMorph = null
        val startOpenness = cardOpenness.coerceIn(0f, 1f)
        cardAnimator?.cancel()
        val outgoing = expandedView
        expandedView = null
        outgoing?.let { tick(it) }

        addPillView(startHidden = true)
        val newPill = pillView
        val newParams = newPill?.layoutParams as? WindowManager.LayoutParams
        val pillOffsetX = newParams?.x ?: 0
        newPill?.let { p ->
            p.animate().cancel()
            p.alpha = 0f
            p.animate()
                .alpha(1f)
                .setStartDelay((COLLAPSE_MS * 0.35f).toLong())
                .setDuration((COLLAPSE_MS * 0.5f).toLong())
                .setInterpolator(DecelerateInterpolator())
                .start()
        }

        if (outgoing != null) {
            outgoing.setOnTouchListener(null)
            (outgoing.layoutParams as? WindowManager.LayoutParams)?.let { lp ->
                lp.flags = lp.flags or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
                try { windowManager.updateViewLayout(outgoing, lp) } catch (_: Throwable) {}
            }
            dyingViews.add(outgoing)
            val finish = {
                outgoing.alpha = 0f
                outgoing.postOnAnimation {
                    dyingViews.remove(outgoing)
                    removeWindowSafely(outgoing)
                }
            }
            val w = outgoing.width
            val h = outgoing.height
            if (w <= 0 || h <= 0) {
                finish()
            } else {
                (outgoing as? ViewGroup)?.let { g ->
                    for (i in 0 until g.childCount) {
                        g.getChildAt(i).animate().cancel()
                        g.getChildAt(i).animate().alpha(0f).setStartDelay(0L).setDuration(110L).start()
                    }
                }
                animateOpenness(
                    view = outgoing,
                    spec = buildSpec(w, h, pillOffsetX),
                    from = startOpenness,
                    to = 0f,
                    durationMs = COLLAPSE_MS,
                    timing = collapseInterpolator,
                ) { finish() }
            }
        }
        refreshFromPlayer()
    }

    private fun scheduleAutoCollapse() {
        autoCollapseJob?.cancel()
        autoCollapseJob = scope.launch {
            delay(if (upNextExpanded) 12_000L else AUTO_COLLAPSE_MS)
            collapse()
        }
    }
}
