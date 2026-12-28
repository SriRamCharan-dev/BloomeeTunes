package ls.bloomee.musicplayer

import android.animation.ValueAnimator
import android.app.KeyguardManager
import android.content.*
import android.graphics.*
import android.graphics.drawable.GradientDrawable
import android.media.MediaMetadata
import android.media.browse.MediaBrowser
import android.media.session.MediaController
import android.media.session.PlaybackState
import android.os.*
import android.provider.Settings
import android.text.TextUtils
import android.view.*
import android.view.animation.DecelerateInterpolator
import android.widget.*
import kotlin.math.*

/** A small, non-focusable window owned by Bloomee's own media session. */
internal class PlaybackIsland private constructor(private val app: Context) {
    companion object {
        private var instance: PlaybackIsland? = null
        fun get(context: Context) = instance ?: PlaybackIsland(context.applicationContext).also { instance = it }
    }
    private val prefs = app.getSharedPreferences("player_island", Context.MODE_PRIVATE)
    private val wm = app.getSystemService(WindowManager::class.java)!!
    private val main = Handler(Looper.getMainLooper())
    private val lock = app.getSystemService(KeyguardManager::class.java)!!
    private val power = app.getSystemService(PowerManager::class.java)!!
    private var browser: MediaBrowser? = null
    private var controller: MediaController? = null
    private var panel: LinearLayout? = null
    private var expanded = false
    private var morph: ValueAnimator? = null
    private var observing = false
    private var playing = false
    private var paused = false
    private lateinit var art: ImageView
    private lateinit var title: TextView
    private lateinit var artist: TextView
    private lateinit var toggle: ImageButton
    private lateinit var meter: Meter
    private lateinit var controls: LinearLayout
    private lateinit var params: WindowManager.LayoutParams
    private fun dp(n: Int) = (n * app.resources.displayMetrics.density).roundToInt()
    private fun allowed() = Settings.canDrawOverlays(app)
    fun enabled() = prefs.getBoolean("enabled", false) && allowed()
    fun setEnabled(value: Boolean) {
        prefs.edit().putBoolean("enabled", value).apply()
        if (!value) foreground()
    }

    private val timeout = Runnable { foreground() }
    private val collapse = Runnable { resize(false) }
    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == Intent.ACTION_SCREEN_OFF) hide() else refresh()
        }
    }
    private val callback = object : MediaController.Callback() {
        override fun onMetadataChanged(metadata: MediaMetadata?) = refresh()
        override fun onPlaybackStateChanged(state: PlaybackState?) = refresh()
        override fun onSessionDestroyed() = foreground()
    }

    fun foreground() {
        playing=false; paused=false
        main.removeCallbacks(timeout)
        hide()
        controller?.unregisterCallback(callback)
        controller = null
        browser?.disconnect()
        browser = null
        if (observing) app.unregisterReceiver(receiver)
        observing = false
    }

    fun background() {
        if (!enabled() || browser != null) return
        // Connect only to our existing audio service. No notification listener
        // or second playback engine, and no access to other apps' sessions.
        val service = ComponentName(app, "com.ryanheise.audioservice.AudioService")
        val connection = object : MediaBrowser.ConnectionCallback() {
            override fun onConnected() {
                val source = browser ?: return
                if (!source.isConnected) return
                controller = MediaController(app, source.sessionToken).also {
                    it.registerCallback(callback, main)
                }
                val filter = IntentFilter(Intent.ACTION_SCREEN_OFF).apply {
                    addAction(Intent.ACTION_USER_PRESENT)
                    addAction(Intent.ACTION_SCREEN_ON)
                    addAction(Intent.ACTION_CONFIGURATION_CHANGED)
                }
                if (Build.VERSION.SDK_INT >= 33) app.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
                else app.registerReceiver(receiver, filter)
                observing = true
                refresh()
            }
            override fun onConnectionSuspended() = foreground()
            override fun onConnectionFailed() = foreground()
        }
        runCatching {
            browser = MediaBrowser(app, service, connection, null)
            browser?.connect()
        }.onFailure { foreground() }
    }

    private fun refresh() {
        val session = controller ?: return
        val state = session.playbackState?.state
        val active = state == PlaybackState.STATE_PLAYING || state == PlaybackState.STATE_BUFFERING ||
            state == PlaybackState.STATE_CONNECTING || state == PlaybackState.STATE_SKIPPING_TO_NEXT ||
            state == PlaybackState.STATE_SKIPPING_TO_PREVIOUS
        if (!enabled() || (!active && (state != PlaybackState.STATE_PAUSED || !playing))) {
            foreground()
            return
        }
        if (active) {
            playing = true; paused=false
            main.removeCallbacks(timeout)
        } else if (!paused) {
            paused=true; main.postDelayed(timeout, 15000)
        }
        if (lock.isKeyguardLocked || !power.isInteractive) { hide(); return }
        val data = session.metadata ?: return
        if (panel == null && active) show()
        if (panel == null) return
        title.text = data.getString(MediaMetadata.METADATA_KEY_TITLE) ?: "Bloomee"
        artist.text = data.getString(MediaMetadata.METADATA_KEY_ARTIST) ?: "Bloomee Personal"
        val cover = data.getBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART) ?: data.description.iconBitmap
        if (cover != null) art.setImageBitmap(cover) else art.setImageResource(R.mipmap.ic_launcher)
        meter.running = active
        meter.invalidate()
        toggle.setImageResource(if (active) R.drawable.island_pause else R.drawable.island_play)
        toggle.contentDescription = if (active) "Pause" else "Play"
    }

    private fun hide() {
        main.removeCallbacks(collapse)
        morph?.cancel()
        morph = null
        panel?.let { art.setImageDrawable(null); runCatching { wm.removeViewImmediate(it) } }
        panel = null
        expanded = false
    }

    private fun button(icon: Int, label: String, action: () -> Unit) = ImageButton(app).apply {
        contentDescription = label
        setBackgroundColor(Color.TRANSPARENT)
        setImageResource(icon)
        setColorFilter(if (label == "Open Bloomee" || label == "Hide player") Color.LTGRAY else Color.WHITE)
        setOnClickListener { action() }
    }
    private fun text(size: Float, color: Int) = TextView(app).apply {
        textSize = size
        setTextColor(color)
        isSingleLine = true
        ellipsize = TextUtils.TruncateAt.END
    }
    private fun width(open: Boolean) = min(dp(if (open) 318 else 204),
        (app.resources.displayMetrics.widthPixels - dp(24)).coerceAtLeast(dp(176)))

    @Suppress("DEPRECATION")
    private fun show() {
        val type = if (Build.VERSION.SDK_INT >= 26) WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
                   else WindowManager.LayoutParams.TYPE_PHONE
        params = WindowManager.LayoutParams(width(false), dp(48), type,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL,
            PixelFormat.TRANSLUCENT).apply {
            gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
            y = dp(5)
            setTitle("Bloomee playback")
        }
        val root = LinearLayout(app).apply {
            orientation = LinearLayout.VERTICAL
            background = GradientDrawable().apply {
                setColor(Color.rgb(12,12,16))
                cornerRadius = dp(24).toFloat()
                setStroke(dp(1),Color.argb(50,255,255,255))
            }
            clipToOutline = true
            elevation = dp(6).toFloat()
        }
        val row = LinearLayout(app).apply {
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(8),0,dp(12),0)
            setOnClickListener { resize(!expanded) }
            setOnLongClickListener { foreground(); true }
        }
        art = ImageView(app).apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
            background = GradientDrawable().apply { cornerRadius = dp(10).toFloat(); setColor(Color.DKGRAY) }
            clipToOutline = true
        }
        row.addView(art,dp(32),dp(32))
        val labels = LinearLayout(app).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(10),0,dp(6),0)
        }
        title = text(14f,Color.WHITE).apply { typeface = Typeface.DEFAULT_BOLD }
        artist = text(11f,Color.LTGRAY).apply { visibility = View.GONE }
        labels.addView(title)
        labels.addView(artist)
        row.addView(labels,LinearLayout.LayoutParams(0,-2,1f))
        meter = Meter(app)
        row.addView(meter,dp(28),dp(22))
        root.addView(row,-1,dp(48))
        controls = LinearLayout(app).apply { gravity = Gravity.CENTER; visibility = View.GONE }
        toggle = button(R.drawable.island_pause,"Pause") {
            controller?.let { if (meter.running) it.transportControls.pause() else it.transportControls.play() }
        }
        toggle.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(Color.rgb(231,229,255))
        }
        toggle.setColorFilter(Color.BLACK)
        val buttons = listOf(
            button(R.drawable.island_open,"Open Bloomee") {
                app.packageManager.getLaunchIntentForPackage(app.packageName)?.let { intent ->
                    runCatching { app.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
                }
            },
            button(R.drawable.island_previous,"Previous") { controller?.transportControls?.skipToPrevious() },
            toggle,
            button(R.drawable.island_next,"Next") { controller?.transportControls?.skipToNext() },
            button(R.drawable.island_close,"Hide player") { foreground() })
        for (b in buttons) {
            val slot = FrameLayout(app)
            slot.addView(b, FrameLayout.LayoutParams(dp(48), dp(48), Gravity.CENTER))
            controls.addView(slot, LinearLayout.LayoutParams(0, dp(48), 1f))
        }
        root.addView(controls,-1,dp(48))
        runCatching { wm.addView(root,params); panel=root }.onFailure { foreground() }
    }

    private fun resize(open: Boolean) {
        val view = panel ?: return
        main.removeCallbacks(collapse)
        if (open) main.postDelayed(collapse,10000)
        expanded = open
        morph?.cancel()
        val w = params.width
        val h = params.height
        val targetWidth = width(open)
        val targetHeight = dp(if(open) 102 else 48)
        artist.visibility = if(open) View.VISIBLE else View.GONE
        controls.visibility = artist.visibility
        morph = ValueAnimator.ofFloat(0f,1f).apply {
            duration = 245
            interpolator = DecelerateInterpolator()
            addUpdateListener {
                val f = it.animatedValue as Float
                params.width = w + ((targetWidth-w)*f).roundToInt()
                params.height = h + ((targetHeight-h)*f).roundToInt()
                if(panel === view) runCatching { wm.updateViewLayout(view,params) }.onFailure { foreground() }
            }
            start()
        }
    }

    private class Meter(context: Context): View(context) {
        var running = true
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.rgb(188,177,255) }
        override fun onDraw(canvas: Canvas) {
            val moving = running && (Build.VERSION.SDK_INT < 26 || ValueAnimator.areAnimatorsEnabled())
            val t = SystemClock.uptimeMillis() / 175.0
            val unit = width / 5f
            for(i in 0..4) {
                val amp = if(moving) (0.48 + 0.34*sin(t+i*1.76)).toFloat() else 0.25f
                val y = height * (1f-amp)/2
                canvas.drawRoundRect(unit*(i+.2f),y,unit*(i+.8f),height-y,unit,unit,paint)
            }
            if(moving) postInvalidateDelayed(55)
        }
    }
}
