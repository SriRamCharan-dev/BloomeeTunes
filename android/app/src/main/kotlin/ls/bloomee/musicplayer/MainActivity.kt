package ls.bloomee.musicplayer

import android.app.UiModeManager
import android.content.Intent
import android.content.res.Configuration
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioMixerAttributes
import android.os.Build
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.annotation.RequiresApi
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.ConcurrentLinkedQueue
import java.util.concurrent.Executor
import java.util.concurrent.Executors

/** Consume document URIs while their grants are valid; Flutter receives private files. */
class MainActivity : AudioServiceActivity() {
    private val downloadStorage by lazy { DownloadStorage(this) }
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val mainExecutor = Executor { main.post(it) }
    private var channel: MethodChannel? = null
    private var budsChannel: MethodChannel? = null
    private var spatialChannel: MethodChannel? = null
    private var audioDeviceCallback: AudioDeviceCallback? = null
    private var mixerAttributesListener: Any? = null
    private var audioManagerRef: AudioManager? = null
    private var activeUsbBitPerfectDeviceId: Int? = null
    private var activeUsbNativeRateDeviceId: Int? = null
    private var lastMixerChangeElapsedMs: Long = -1L
    private var pendingUsbStatusDispatch: Runnable? = null
    private val isMediaTek: Boolean by lazy { isMediaTekDevice() }
    private val errors = ConcurrentLinkedQueue<String>()
    private val sharedTexts = ConcurrentLinkedQueue<String>()

    override fun onStart() {
        super.onStart()
        PlaybackIsland.get(this).foreground()
    }

    override fun onStop() {
        super.onStop()
        if (!isChangingConfigurations) PlaybackIsland.get(this).background()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        cleanupAudioCallbacks()
        val island = PlaybackIsland.get(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ls.bloomee/island")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "enabled" -> result.success(island.enabled())
                    "set" -> {
                        val enable = call.arguments == true
                        island.setEnabled(enable)
                        if (enable && !android.provider.Settings.canDrawOverlays(this)) {
                            val settings = Intent(android.provider.Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                                Uri.parse("package:" + packageName))
                            if (runCatching { startActivity(settings) }.isFailure) {
                                island.setEnabled(false)
                                result.error("unavailable", "Overlay access unavailable", null)
                                return@setMethodCallHandler
                            }
                        }
                        result.success(island.enabled())
                    }
                    else -> result.notImplemented()
                }
            }
        val audio = applicationContext.getSystemService(AUDIO_SERVICE) as AudioManager
        audioManagerRef = audio
        budsChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ls.bloomee/buds")
        budsChannel!!.setMethodCallHandler { call, result ->
            when (call.method) {
                "connected" -> result.success(detectBudsPro3(audio))
                else -> result.notImplemented()
            }
        }
        val callback = object : AudioDeviceCallback() {
            override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>?) {
                main.post {
                    budsChannel?.invokeMethod("changed", detectBudsPro3(audio))
                    val addedUsb = addedDevices?.filter { isUsbOutputDevice(it) }.orEmpty()
                    if (addedUsb.isNotEmpty()) {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE &&
                            isCarModeActive()
                        ) {
                            val outputs = runCatching {
                                audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
                                    .filter { isUsbOutputDevice(it) }
                            }.getOrElse { emptyList() }
                            val combined = (outputs + addedUsb).distinctBy { it.id }
                            clearPreferredIfCarMode(audio, mediaAttributes(), combined)
                        }
                        scheduleUsbStatusBroadcast(audio)
                    }
                }
            }

            override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>?) {
                main.post {
                    budsChannel?.invokeMethod("changed", detectBudsPro3(audio))
                    val removedUsb = removedDevices?.filter { isUsbOutputDevice(it) }.orEmpty()
                    if (removedUsb.isNotEmpty()) {
                        val attrs = mediaAttributes()
                        for (dev in removedUsb) {
                            // Urgent disconnect cleanup: never throttled/swallowed by debounce.
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                                UsbBitPerfectApi34.clearPreferred(audio, attrs, dev)
                            }
                            if (activeUsbBitPerfectDeviceId == dev.id) {
                                activeUsbBitPerfectDeviceId = null
                            }
                            if (activeUsbNativeRateDeviceId == dev.id) {
                                activeUsbNativeRateDeviceId = null
                            }
                        }
                        scheduleUsbStatusBroadcast(audio)
                    }
                }
            }
        }
        audioDeviceCallback = callback
        audio.registerAudioDeviceCallback(callback, main)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            mixerAttributesListener = UsbBitPerfectApi34.registerListener(
                audio,
                mediaAttributes(),
                mainExecutor,
            ) { device, modeKey ->
                val channel = spatialChannel ?: return@registerListener
                when (modeKey) {
                    "bit_perfect" -> {
                        if (isUsbOutputDevice(device)) {
                            activeUsbBitPerfectDeviceId = device.id
                            if (activeUsbNativeRateDeviceId == device.id) {
                                activeUsbNativeRateDeviceId = null
                            }
                        }
                    }
                    "native_rate" -> {
                        if (activeUsbBitPerfectDeviceId == device.id) {
                            activeUsbBitPerfectDeviceId = null
                        }
                        if (isUsbOutputDevice(device)) {
                            activeUsbNativeRateDeviceId = device.id
                        }
                    }
                    else -> {
                        if (activeUsbBitPerfectDeviceId == device.id) {
                            activeUsbBitPerfectDeviceId = null
                        }
                        if (activeUsbNativeRateDeviceId == device.id) {
                            activeUsbNativeRateDeviceId = null
                        }
                    }
                }
                channel.invokeMethod(
                    "usbBitPerfectChanged",
                    usbBitPerfectStatus(audio),
                )
            }
        }
        spatialChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ls.bloomee/spatial")
        spatialChannel!!.setMethodCallHandler { call, result ->
            when (call.method) {
                "openBluetooth" -> {
                    val opened = runCatching {
                        applicationContext.startActivity(
                            Intent(android.provider.Settings.ACTION_BLUETOOTH_SETTINGS)
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        )
                    }.isSuccess
                    result.success(opened)
                }
                "audioRoute" -> {
                    val route = runCatching { detectAudioRoute(audio) }
                        .getOrElse { mapOf("kind" to "unknown", "name" to null) }
                    result.success(route)
                }
                "usbBitPerfectStatus" -> result.success(usbBitPerfectStatus(audio))
                "setUsbBitPerfect" -> {
                    val enabled = (call.argument<Any?>("enabled") as? Boolean) ?: false
                    val requestedRate = parseSafeIntArg(call.argument<Any?>("sampleRate"))
                        ?.takeIf { it > 0 }
                    val requestedEncoding = call.argument<Any?>("encoding") as? String
                    val requestedEncodingCode = parseSafeIntArg(call.argument<Any?>("encodingCode"))
                    result.success(
                        setUsbBitPerfect(
                            audio = audio,
                            enabled = enabled,
                            requestedRate = requestedRate,
                            requestedEncoding = requestedEncoding,
                            channels = parseSafeIntArg(call.argument<Any?>("channels")),
                            requestedEncodingCode = requestedEncodingCode,
                        )
                    )
                }
                "status" -> {
                    if (Build.VERSION.SDK_INT < 33) {
                        result.success(mapOf("ready" to false, "tracker" to false))
                    } else {
                        val spatializer = audio.spatializer
                        val music = mediaAttributes()
                        val surround = AudioFormat.Builder()
                            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                            .setChannelMask(AudioFormat.CHANNEL_OUT_5POINT1)
                            .setSampleRate(48000).build()
                        val ready = spatializer.isEnabled && spatializer.isAvailable &&
                            spatializer.canBeSpatialized(music, surround)
                        result.success(mapOf("ready" to ready,
                            "tracker" to (ready && spatializer.isHeadTrackerAvailable)))
                    }
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ls.bloomee/download_storage")
            .setMethodCallHandler(downloadStorage::handle)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ls.bloomee/imports")
        channel!!.setMethodCallHandler { call, result ->
            when (call.method) {
                "texts" -> {
                    val messages = mutableListOf<String>()
                    while (true) { messages.add(sharedTexts.poll() ?: break) }
                    result.success(messages)
                }
                "errors" -> {
                    val messages = mutableListOf<String>()
                    while (true) { messages.add(errors.poll() ?: break) }
                    result.success(messages)
                }
                "pending" -> {
                    val pending = cacheDir.listFiles()?.filter {
                        it.isDirectory && it.name.startsWith("bloomee_import_") && File(it, ".pending").exists()
                    }?.sortedBy { it.lastModified() }?.mapNotNull { dir ->
                        dir.listFiles()?.firstOrNull { it.name != ".pending" }?.absolutePath
                    } ?: emptyList<String>()
                    result.success(pending)
                }
                "acknowledge" -> {
                    val path = call.argument<String>("path")
                    if (path != null) {
                        val parent = File(path).canonicalFile.parentFile
                        if (parent?.parentFile == cacheDir.canonicalFile && parent.name.startsWith("bloomee_import_")) {
                            File(parent, ".pending").delete()
                        }
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        receive(intent)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        cleanupAudioCallbacks()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        // Do NOT clearPreferredMixerAttributes here: Activity rotation destroys
        // the Activity while AudioService continues playback.
        cleanupAudioCallbacks()
        super.onDestroy()
    }

    private fun cleanupAudioCallbacks() {
        pendingUsbStatusDispatch?.let { main.removeCallbacks(it) }
        pendingUsbStatusDispatch = null
        val mgr = audioManagerRef
        audioDeviceCallback?.let { cb ->
            if (mgr != null) runCatching { mgr.unregisterAudioDeviceCallback(cb) }
        }
        audioDeviceCallback = null
        mixerAttributesListener?.let { listener ->
            if (mgr != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                UsbBitPerfectApi34.unregisterListener(mgr, listener)
            }
        }
        mixerAttributesListener = null
        budsChannel?.setMethodCallHandler(null)
        budsChannel = null
        spatialChannel?.setMethodCallHandler(null)
        spatialChannel = null
    }

    private fun scheduleUsbStatusBroadcast(audio: AudioManager) {
        pendingUsbStatusDispatch?.let { main.removeCallbacks(it) }
        val task = Runnable {
            pendingUsbStatusDispatch = null
            val channel = spatialChannel ?: return@Runnable
            channel.invokeMethod(
                "usbBitPerfectChanged",
                usbBitPerfectStatus(audio),
            )
        }
        pendingUsbStatusDispatch = task
        main.postDelayed(task, DEVICE_CHANGE_DEBOUNCE_MS)
    }

    private fun isCarModeActive(): Boolean = runCatching {
        val uiMode = applicationContext.getSystemService(UI_MODE_SERVICE) as? UiModeManager
        uiMode?.currentModeType == Configuration.UI_MODE_TYPE_CAR
    }.getOrDefault(false)

    private fun isMediaTekDevice(): Boolean = runCatching {
        val socModel = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            Build.SOC_MODEL.orEmpty()
        } else {
            ""
        }
        val hardware = Build.HARDWARE.orEmpty()
        val manufacturer = Build.MANUFACTURER.orEmpty()
        MEDIATEK_REGEX.containsMatchIn("$hardware $manufacturer $socModel")
    }.getOrDefault(false)

    private fun isMixerWriteThrottled(nowElapsedMs: Long): Boolean {
        val last = lastMixerChangeElapsedMs
        return last >= 0L && (nowElapsedMs - last) in 0L until MIXER_DEBOUNCE_MS
    }

    private fun updateTrackedIdsFromLive(device: AudioDeviceInfo?, live: Map<String, Any?>) {
        val mode = live["mixerMode"] as? String
        if (device == null) {
            activeUsbBitPerfectDeviceId = null
            activeUsbNativeRateDeviceId = null
            return
        }
        when (mode) {
            "bit_perfect" -> {
                if (live["active"] == true) {
                    activeUsbBitPerfectDeviceId = device.id
                    if (activeUsbNativeRateDeviceId == device.id) {
                        activeUsbNativeRateDeviceId = null
                    }
                } else if (activeUsbBitPerfectDeviceId == device.id) {
                    activeUsbBitPerfectDeviceId = null
                }
            }
            "native_rate" -> {
                if (activeUsbBitPerfectDeviceId == device.id) {
                    activeUsbBitPerfectDeviceId = null
                }
                activeUsbNativeRateDeviceId = device.id
            }
            else -> {
                if (activeUsbBitPerfectDeviceId == device.id) {
                    activeUsbBitPerfectDeviceId = null
                }
                if (activeUsbNativeRateDeviceId == device.id) {
                    activeUsbNativeRateDeviceId = null
                }
            }
        }
    }

    @RequiresApi(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
    private fun clearPreferredIfCarMode(
        audio: AudioManager,
        attrs: AudioAttributes,
        devices: List<AudioDeviceInfo>,
    ): String? {
        var clearReason: String? = null
        var wroteAny = false
        for (dev in devices) {
            val isTracked = dev.id == activeUsbBitPerfectDeviceId ||
                dev.id == activeUsbNativeRateDeviceId
            if (!isTracked && !UsbBitPerfectApi34.hasPreferred(audio, attrs, dev)) {
                continue
            }
            val err = UsbBitPerfectApi34.clearPreferred(audio, attrs, dev)
            wroteAny = true
            if (err == null) {
                if (activeUsbBitPerfectDeviceId == dev.id) {
                    activeUsbBitPerfectDeviceId = null
                }
                if (activeUsbNativeRateDeviceId == dev.id) {
                    activeUsbNativeRateDeviceId = null
                }
            } else if (err == "permission_denied" || clearReason == null) {
                clearReason = err
            }
        }
        if (wroteAny) {
            lastMixerChangeElapsedMs = SystemClock.elapsedRealtime()
        }
        return clearReason
    }

    private fun mediaAttributes(): AudioAttributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA)
        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
        .build()

    private fun isUsbOutputDevice(device: AudioDeviceInfo): Boolean {
        if (!device.isSink) return false
        return device.type == AudioDeviceInfo.TYPE_USB_DEVICE ||
            (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                device.type == AudioDeviceInfo.TYPE_USB_HEADSET)
    }

    private fun findUsbOutputDevice(audio: AudioManager): AudioDeviceInfo? {
        val preferredOutputs: List<AudioDeviceInfo> =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                runCatching { audio.getAudioDevicesForAttributes(mediaAttributes()) }
                    .getOrNull()
                    ?.filter { isUsbOutputDevice(it) }
                    .orEmpty()
            } else {
                emptyList()
            }
        val allOutputs: List<AudioDeviceInfo> = runCatching {
            audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).filter { isUsbOutputDevice(it) }
        }.getOrElse { emptyList() }
        val candidates = if (Build.VERSION.SDK_INT >= 34) preferredOutputs else allOutputs
        val trackedId = activeUsbBitPerfectDeviceId ?: activeUsbNativeRateDeviceId
        if (trackedId != null) {
            candidates.firstOrNull { it.id == trackedId }?.let { return it }

        }
        return candidates.firstOrNull()
    }

    private fun usbBitPerfectStatus(audio: AudioManager): Map<String, Any?> {
        val carMode = isCarModeActive()
        val mtk = isMediaTek
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            return baseUsbStatusMap(
                apiSupported = false,
                deviceConnected = false,
                isCarMode = carMode,
                mediaTekCaution = mtk,
                reason = "api_unsupported",
            )
        }
        val attrs = mediaAttributes()
        val device = findUsbOutputDevice(audio)
        if (carMode) {
            val outputs = runCatching {
                audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).filter { isUsbOutputDevice(it) }
            }.getOrElse { emptyList() }
            val clearErr = clearPreferredIfCarMode(audio, attrs, outputs)
            val live = UsbBitPerfectApi34.queryStatus(
                audio = audio,
                attrs = attrs,
                device = device,
                isCarMode = true,
                mediaTekCaution = mtk,
            ).toMutableMap()
            updateTrackedIdsFromLive(device, live)
            if (live["active"] != true) {
                live["active"] = false
                live["mixerMode"] = "none"
                live["sampleRate"] = null
                live["encoding"] = null
                live["encodingCode"] = null
                live["reason"] = "car_mode_blocked"
            } else {
                live["isCarMode"] = true
                live["reason"] = clearErr ?: "car_mode_blocked"
            }
            return live
        }
        val status = UsbBitPerfectApi34.queryStatus(
            audio = audio,
            attrs = attrs,
            device = device,
            isCarMode = false,
            mediaTekCaution = mtk,
        )
        updateTrackedIdsFromLive(device, status)
        return status
    }

    private fun setUsbBitPerfect(
        audio: AudioManager,
        enabled: Boolean,
        requestedRate: Int?,
        requestedEncoding: String?,
        requestedEncodingCode: Int?,
        channels: Int?,
    ): Map<String, Any?> {
        val carMode = isCarModeActive()
        val mtk = isMediaTek
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            return baseUsbStatusMap(
                apiSupported = false,
                deviceConnected = false,
                isCarMode = carMode,
                mediaTekCaution = mtk,
                reason = "api_unsupported",
            )
        }
        val attrs = mediaAttributes()
        if (!enabled) {
            // Urgent disable: never throttled/swallowed by debounce.
            var clearReason: String? = null
            val outputs = runCatching {
                audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).filter { isUsbOutputDevice(it) }
            }.getOrElse { emptyList() }
            val clearedIds = mutableSetOf<Int>()
            for (dev in outputs) {
                val err = UsbBitPerfectApi34.clearPreferred(audio, attrs, dev)
                if (err == null) {
                    clearedIds.add(dev.id)
                } else if (err == "permission_denied") {
                    clearReason = err
                } else if (clearReason == null) {
                    clearReason = err
                }
            }
            if (outputs.isNotEmpty()) {
                lastMixerChangeElapsedMs = SystemClock.elapsedRealtime()
            }
            val outputIds = outputs.map { it.id }.toSet()
            // Clear tracked device IDs ONLY when clearPreferred succeeded or the
            // device is no longer attached, before re-querying live status.
            activeUsbBitPerfectDeviceId?.let { tracked ->
                if (tracked in clearedIds || tracked !in outputIds) {
                    activeUsbBitPerfectDeviceId = null
                }
            }
            activeUsbNativeRateDeviceId?.let { tracked ->
                if (tracked in clearedIds || tracked !in outputIds) {
                    activeUsbNativeRateDeviceId = null
                }
            }
            val live = usbBitPerfectStatus(audio).toMutableMap()
            if (clearReason != null &&
                (live["reason"] == null ||
                    clearReason == "permission_denied" ||
                    live["active"] == true)
            ) {
                live["reason"] = clearReason
            }
            return live
        }
        val outputs = runCatching {
            audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).filter { isUsbOutputDevice(it) }
        }.getOrElse { emptyList() }
        val device = findUsbOutputDevice(audio)
        if (carMode) {
            // Urgent Car Mode block/clear: never throttled by debounce.
            val clearErr = clearPreferredIfCarMode(audio, attrs, outputs)
            val live = UsbBitPerfectApi34.queryStatus(
                audio = audio,
                attrs = attrs,
                device = device,
                isCarMode = true,
                mediaTekCaution = mtk,
            ).toMutableMap()
            updateTrackedIdsFromLive(device, live)
            if (live["active"] != true) {
                live["active"] = false
                live["mixerMode"] = "none"
                live["sampleRate"] = null
                live["encoding"] = null
                live["encodingCode"] = null
                live["reason"] = "car_mode_blocked"
            } else {
                live["isCarMode"] = true
                live["reason"] = clearErr ?: "car_mode_blocked"
            }
            return live
        }
        if (isMixerWriteThrottled(SystemClock.elapsedRealtime())) {
            val live = usbBitPerfectStatus(audio).toMutableMap()
            live["reason"] = "throttled"
            return live
        }
        // Clear any previously tracked *different* USB DAC before applying to the new device.
        var clearedOther = false
        if (device != null) {
            val prevIds = listOfNotNull(
                activeUsbBitPerfectDeviceId,
                activeUsbNativeRateDeviceId,
            ).distinct()
            for (prevId in prevIds) {
                if (prevId == device.id) continue
                val prevDev = outputs.firstOrNull { it.id == prevId }
                if (prevDev != null) {
                    val clearErr = UsbBitPerfectApi34.clearPreferred(audio, attrs, prevDev)
                    clearedOther = true
                    if (clearErr == null) {
                        if (activeUsbBitPerfectDeviceId == prevId) {
                            activeUsbBitPerfectDeviceId = null
                        }
                        if (activeUsbNativeRateDeviceId == prevId) {
                            activeUsbNativeRateDeviceId = null
                        }
                    }
                } else {
                    if (activeUsbBitPerfectDeviceId == prevId) {
                        activeUsbBitPerfectDeviceId = null
                    }
                    if (activeUsbNativeRateDeviceId == prevId) {
                        activeUsbNativeRateDeviceId = null
                    }
                }
            }
        }
        val result = UsbBitPerfectApi34.setBitPerfect(
            audio = audio,
            attrs = attrs,
            device = device,
            requestedRate = requestedRate,
            channels = channels,
            requestedEncodingKey = requestedEncoding,
            requestedEncodingCode = requestedEncodingCode,
            mediaTekCaution = mtk,
        )
        if (clearedOther || result.wroteMixer) {
            lastMixerChangeElapsedMs = SystemClock.elapsedRealtime()
        }
        if (device != null) {
            if (result.activeBitPerfect) {
                activeUsbBitPerfectDeviceId = device.id
                if (activeUsbNativeRateDeviceId == device.id) {
                    activeUsbNativeRateDeviceId = null
                }
            } else if (result.activeNativeRate) {
                if (activeUsbBitPerfectDeviceId == device.id) {
                    activeUsbBitPerfectDeviceId = null
                }
                activeUsbNativeRateDeviceId = device.id
            } else {
                if (activeUsbBitPerfectDeviceId == device.id) {
                    activeUsbBitPerfectDeviceId = null
                }
                if (activeUsbNativeRateDeviceId == device.id) {
                    activeUsbNativeRateDeviceId = null
                }
            }
        }
        return result.status
    }

    @RequiresApi(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
    private object UsbBitPerfectApi34 {
        data class MixerApplyResult(
            val activeBitPerfect: Boolean,
            val activeNativeRate: Boolean,
            val status: Map<String, Any?>,
            val wroteMixer: Boolean,
        )

        fun encodingToKey(encoding: Int): String = when (encoding) {
            AudioFormat.ENCODING_PCM_16BIT -> "pcm_16bit"
            AudioFormat.ENCODING_PCM_24BIT_PACKED -> "pcm_24bit_packed"
            AudioFormat.ENCODING_PCM_32BIT -> "pcm_32bit"
            AudioFormat.ENCODING_PCM_FLOAT -> "pcm_float"
            else -> "unknown"
        }

        private fun keyToEncoding(key: String?): Int? = when (key?.trim()?.lowercase()) {
            "pcm_16bit" -> AudioFormat.ENCODING_PCM_16BIT
            "pcm_24bit_packed" -> AudioFormat.ENCODING_PCM_24BIT_PACKED
            "pcm_32bit" -> AudioFormat.ENCODING_PCM_32BIT
            "pcm_float" -> AudioFormat.ENCODING_PCM_FLOAT
            else -> null
        }

        private fun encodingRank(encoding: Int): Int = when (encoding) {
            AudioFormat.ENCODING_PCM_24BIT_PACKED -> 4
            AudioFormat.ENCODING_PCM_32BIT -> 3
            AudioFormat.ENCODING_PCM_16BIT -> 2
            AudioFormat.ENCODING_PCM_FLOAT -> 1
            else -> 0
        }

        private fun rateRank(sampleRate: Int): Int = when {
            sampleRate == 48000 -> 1_000_000
            sampleRate == 44100 -> 900_000
            sampleRate in 1..192000 -> sampleRate
            else -> -1
        }

        private fun compareCandidates(a: AudioMixerAttributes, b: AudioMixerAttributes): Int {
            val fa = a.format
            val fb = b.format
            val aStereo = if (fa.channelMask == AudioFormat.CHANNEL_OUT_STEREO) 1 else 0
            val bStereo = if (fb.channelMask == AudioFormat.CHANNEL_OUT_STEREO) 1 else 0
            if (aStereo != bStereo) return bStereo.compareTo(aStereo)
            val rateCmp = rateRank(fb.sampleRate).compareTo(rateRank(fa.sampleRate))
            if (rateCmp != 0) return rateCmp
            return encodingRank(fb.encoding).compareTo(encodingRank(fa.encoding))
        }

        private fun selectMixer(
            candidates: List<AudioMixerAttributes>,
            requestedRate: Int?,
            requestedEncoding: Int?,
        ): AudioMixerAttributes? {
            if (candidates.isEmpty()) return null
            val comparator = Comparator<AudioMixerAttributes> { a, b -> compareCandidates(a, b) }
            if (requestedRate != null && requestedEncoding != null) {
                val exact = candidates.filter {
                    it.format.sampleRate == requestedRate && it.format.encoding == requestedEncoding
                }
                if (exact.isNotEmpty()) return exact.minWithOrNull(comparator)
            }
            if (requestedRate != null) {
                val byRate = candidates.filter { it.format.sampleRate == requestedRate }
                if (byRate.isNotEmpty()) return byRate.minWithOrNull(comparator)
            }
            if (requestedEncoding != null) {
                val byEnc = candidates.filter { it.format.encoding == requestedEncoding }
                if (byEnc.isNotEmpty()) return byEnc.minWithOrNull(comparator)
            }
            return candidates.minWithOrNull(comparator)
        }

        fun registerListener(
            audio: AudioManager,
            attrs: AudioAttributes,
            executor: Executor,
            onChanged: (device: AudioDeviceInfo, modeKey: String) -> Unit,
        ): Any? {
            // Parameter 0 (AudioAttributes) and parameter 1 (AudioDeviceInfo) are
            // @NonNull in android-34/android.jar; parameter 2 (mixer) is @Nullable.
            val listener = AudioManager.OnPreferredMixerAttributesChangedListener { changedAttrs, device, mixer ->
                if (changedAttrs.usage != attrs.usage ||
                    changedAttrs.contentType != attrs.contentType
                ) {
                    return@OnPreferredMixerAttributesChangedListener
                }
                val modeKey = when (mixer?.mixerBehavior) {
                    AudioMixerAttributes.MIXER_BEHAVIOR_BIT_PERFECT -> "bit_perfect"
                    AudioMixerAttributes.MIXER_BEHAVIOR_DEFAULT -> "native_rate"
                    else -> "none"
                }
                onChanged(device, modeKey)
            }
            return runCatching {
                audio.addOnPreferredMixerAttributesChangedListener(executor, listener)
                listener
            }.getOrNull()
        }

        fun unregisterListener(audio: AudioManager, listener: Any?) {
            val typed = listener as? AudioManager.OnPreferredMixerAttributesChangedListener ?: return
            runCatching { audio.removeOnPreferredMixerAttributesChangedListener(typed) }
        }

        fun hasPreferred(
            audio: AudioManager,
            attrs: AudioAttributes,
            device: AudioDeviceInfo,
        ): Boolean = try {
            audio.getPreferredMixerAttributes(attrs, device) != null
        } catch (_: SecurityException) {
            false
        } catch (_: Exception) {
            false
        } catch (_: LinkageError) {
            false
        }

        fun clearPreferred(audio: AudioManager, attrs: AudioAttributes, device: AudioDeviceInfo): String? {
            return try {
                if (audio.clearPreferredMixerAttributes(attrs, device)) null else "set_failed"
            } catch (_: SecurityException) {
                "permission_denied"
            } catch (_: Exception) {
                "set_failed"
            } catch (_: LinkageError) {
                "set_failed"
            }
        }

        fun queryStatus(
            audio: AudioManager,
            attrs: AudioAttributes,
            device: AudioDeviceInfo?,
            isCarMode: Boolean,
            mediaTekCaution: Boolean,
        ): Map<String, Any?> {
            if (device == null) {
                return baseUsbStatusMap(
                    apiSupported = true,
                    deviceConnected = false,
                    isCarMode = isCarMode,
                    mediaTekCaution = mediaTekCaution,
                    reason = if (isCarMode) "car_mode_blocked" else "no_usb_dac",
                )
            }
            val deviceName = device.productName?.toString()?.trim()?.takeIf { it.isNotEmpty() }
            val allSupported: List<AudioMixerAttributes> = try {
                audio.getSupportedMixerAttributes(device)
            } catch (_: SecurityException) {
                return baseUsbStatusMap(
                    apiSupported = true,
                    deviceConnected = true,
                    isCarMode = isCarMode,
                    mediaTekCaution = mediaTekCaution,
                    deviceId = device.id,
                    deviceName = deviceName,
                    reason = "permission_denied",
                )
            } catch (_: Exception) {
                return baseUsbStatusMap(
                    apiSupported = true,
                    deviceConnected = true,
                    isCarMode = isCarMode,
                    mediaTekCaution = mediaTekCaution,
                    deviceId = device.id,
                    deviceName = deviceName,
                    reason = "query_failed",
                )
            } catch (_: LinkageError) {
                return baseUsbStatusMap(
                    apiSupported = true,
                    deviceConnected = true,
                    isCarMode = isCarMode,
                    mediaTekCaution = mediaTekCaution,
                    deviceId = device.id,
                    deviceName = deviceName,
                    reason = "query_failed",
                )
            }
            val bitPerfectList = allSupported
                .filter { it.mixerBehavior == AudioMixerAttributes.MIXER_BEHAVIOR_BIT_PERFECT }
            val defaultList = allSupported
                .filter { it.mixerBehavior == AudioMixerAttributes.MIXER_BEHAVIOR_DEFAULT }
            val bitPerfectSupported = bitPerfectList.isNotEmpty()
            val nativeRateSupported = defaultList.isNotEmpty()
            if (!bitPerfectSupported && !nativeRateSupported) {
                return baseUsbStatusMap(
                    apiSupported = true,
                    deviceConnected = true,
                    supported = false,
                    nativeRateSupported = false,
                    isCarMode = isCarMode,
                    mediaTekCaution = mediaTekCaution,
                    deviceId = device.id,
                    deviceName = deviceName,
                    reason = "hal_unsupported",
                )
            }
            val listed = if (bitPerfectSupported) bitPerfectList else defaultList
            val rates = listed
                .mapNotNull { it.format.sampleRate.takeIf { r -> r > 0 } }
                .distinct()
                .sorted()
            val encodings = listed
                .map { encodingToKey(it.format.encoding) }
                .filter { it != "unknown" }
                .distinct()
            val preferred: AudioMixerAttributes? = try {
                audio.getPreferredMixerAttributes(attrs, device)
            } catch (_: SecurityException) {
                return baseUsbStatusMap(
                    apiSupported = true,
                    deviceConnected = true,
                    supported = bitPerfectSupported,
                    nativeRateSupported = nativeRateSupported,
                    isCarMode = isCarMode,
                    mediaTekCaution = mediaTekCaution,
                    deviceId = device.id,
                    deviceName = deviceName,
                    supportedSampleRates = rates,
                    supportedEncodings = encodings,
                    reason = "permission_denied",
                )
            } catch (_: Exception) {
                return baseUsbStatusMap(
                    apiSupported = true,
                    deviceConnected = true,
                    supported = bitPerfectSupported,
                    nativeRateSupported = nativeRateSupported,
                    isCarMode = isCarMode,
                    mediaTekCaution = mediaTekCaution,
                    deviceId = device.id,
                    deviceName = deviceName,
                    supportedSampleRates = rates,
                    supportedEncodings = encodings,
                    reason = "query_failed",
                )
            } catch (_: LinkageError) {
                return baseUsbStatusMap(
                    apiSupported = true,
                    deviceConnected = true,
                    supported = bitPerfectSupported,
                    nativeRateSupported = nativeRateSupported,
                    isCarMode = isCarMode,
                    mediaTekCaution = mediaTekCaution,
                    deviceId = device.id,
                    deviceName = deviceName,
                    supportedSampleRates = rates,
                    supportedEncodings = encodings,
                    reason = "query_failed",
                )
            }
            val isBitPerfectActive = bitPerfectSupported &&
                preferred != null &&
                preferred.mixerBehavior == AudioMixerAttributes.MIXER_BEHAVIOR_BIT_PERFECT
            val isNativeRateActive = !isBitPerfectActive &&
                preferred != null &&
                preferred.mixerBehavior == AudioMixerAttributes.MIXER_BEHAVIOR_DEFAULT
            val mixerMode = when {
                isBitPerfectActive -> "bit_perfect"
                isNativeRateActive -> "native_rate"
                else -> "none"
            }
            val activeFormat = if (isBitPerfectActive || isNativeRateActive) {
                preferred?.format
            } else {
                null
            }
            return mapOf(
                "apiSupported" to true,
                "deviceConnected" to true,
                "supported" to bitPerfectSupported,
                "active" to isBitPerfectActive,
                "mixerMode" to mixerMode,
                "nativeRateSupported" to nativeRateSupported,
                "isCarMode" to isCarMode,
                "mediaTekCaution" to mediaTekCaution,
                "deviceId" to device.id,
                "deviceName" to deviceName,
                "sampleRate" to activeFormat?.sampleRate?.takeIf { it > 0 },
                "encoding" to activeFormat?.let { encodingToKey(it.encoding) },
                "encodingCode" to activeFormat?.encoding,
                "supportedSampleRates" to rates,
                "supportedEncodings" to encodings,
                "reason" to if (!bitPerfectSupported) "hal_unsupported" else null,
            )
        }

        fun setBitPerfect(
            audio: AudioManager,
            attrs: AudioAttributes,
            device: AudioDeviceInfo?,
            requestedRate: Int?,
            requestedEncodingKey: String?,
            requestedEncodingCode: Int?,
            channels: Int?,
            mediaTekCaution: Boolean,
        ): MixerApplyResult {
            if (device == null) {
                return MixerApplyResult(
                    activeBitPerfect = false,
                    activeNativeRate = false,
                    status = queryStatus(audio, attrs, null, isCarMode = false, mediaTekCaution = mediaTekCaution),
                    wroteMixer = false,
                )
            }
            val deviceName = device.productName?.toString()?.trim()?.takeIf { it.isNotEmpty() }
            val allSupported: List<AudioMixerAttributes> = try {
                audio.getSupportedMixerAttributes(device)
            } catch (_: SecurityException) {
                return MixerApplyResult(
                    activeBitPerfect = false,
                    activeNativeRate = false,
                    status = baseUsbStatusMap(
                        apiSupported = true,
                        deviceConnected = true,
                        mediaTekCaution = mediaTekCaution,
                        deviceId = device.id,
                        deviceName = deviceName,
                        reason = "permission_denied",
                    ),
                    wroteMixer = false,
                )
            } catch (_: Exception) {
                return MixerApplyResult(
                    activeBitPerfect = false,
                    activeNativeRate = false,
                    status = baseUsbStatusMap(
                        apiSupported = true,
                        deviceConnected = true,
                        mediaTekCaution = mediaTekCaution,
                        deviceId = device.id,
                        deviceName = deviceName,
                        reason = "query_failed",
                    ),
                    wroteMixer = false,
                )
            } catch (_: LinkageError) {
                return MixerApplyResult(
                    activeBitPerfect = false,
                    activeNativeRate = false,
                    status = baseUsbStatusMap(
                        apiSupported = true,
                        deviceConnected = true,
                        mediaTekCaution = mediaTekCaution,
                        deviceId = device.id,
                        deviceName = deviceName,
                        reason = "query_failed",
                    ),
                    wroteMixer = false,
                )
            }
            val reqEnc = requestedEncodingCode ?: keyToEncoding(requestedEncodingKey)
            // Only negotiate a format we can describe. A preferred mixer does
            // not prove that libmpv opened a matching AudioTrack.
            val matching = allSupported.filter {
                requestedRate != null && it.format.sampleRate == requestedRate &&
                    when (channels) {
                        1 -> it.format.channelMask == AudioFormat.CHANNEL_OUT_MONO
                        2 -> it.format.channelMask == AudioFormat.CHANNEL_OUT_STEREO
                        else -> false
                    }
            }
            val bitPerfectCandidates = matching.filter {
                it.mixerBehavior == AudioMixerAttributes.MIXER_BEHAVIOR_BIT_PERFECT &&
                    reqEnc != null && it.format.encoding == reqEnc
            }
            val defaultCandidates = matching.filter {
                it.mixerBehavior == AudioMixerAttributes.MIXER_BEHAVIOR_DEFAULT
            }
            if (bitPerfectCandidates.isEmpty()) {
                if (defaultCandidates.isNotEmpty()) {
                    val nativePool = defaultCandidates
                    val chosenDefault = selectMixer(nativePool, requestedRate, reqEnc)
                    if (chosenDefault != null) {
                        val ok = try {
                            audio.setPreferredMixerAttributes(attrs, device, chosenDefault)
                        } catch (_: SecurityException) {
                            val live = queryStatus(
                                audio,
                                attrs,
                                device,
                                isCarMode = false,
                                mediaTekCaution = mediaTekCaution,
                            ).toMutableMap()
                            live["active"] = false
                            live["supported"] = false
                            live["reason"] = "permission_denied"
                            return MixerApplyResult(
                                activeBitPerfect = false,
                                activeNativeRate = live["mixerMode"] == "native_rate",
                                status = live,
                                wroteMixer = true,
                            )
                        } catch (_: Exception) {
                            val live = queryStatus(
                                audio,
                                attrs,
                                device,
                                isCarMode = false,
                                mediaTekCaution = mediaTekCaution,
                            ).toMutableMap()
                            live["active"] = false
                            live["supported"] = false
                            live["reason"] = "set_failed"
                            return MixerApplyResult(
                                activeBitPerfect = false,
                                activeNativeRate = live["mixerMode"] == "native_rate",
                                status = live,
                                wroteMixer = true,
                            )
                        } catch (_: LinkageError) {
                            val live = queryStatus(
                                audio,
                                attrs,
                                device,
                                isCarMode = false,
                                mediaTekCaution = mediaTekCaution,
                            ).toMutableMap()
                            live["active"] = false
                            live["supported"] = false
                            live["reason"] = "set_failed"
                            return MixerApplyResult(
                                activeBitPerfect = false,
                                activeNativeRate = live["mixerMode"] == "native_rate",
                                status = live,
                                wroteMixer = true,
                            )
                        }
                        val live = queryStatus(
                            audio,
                            attrs,
                            device,
                            isCarMode = false,
                            mediaTekCaution = mediaTekCaution,
                        ).toMutableMap()
                        // Critical safety invariant: MIXER_BEHAVIOR_DEFAULT never sets
                        // active=true or supported=true and never triggers DSP bypass.
                        live["active"] = false
                        live["supported"] = false
                        if (!ok || live["mixerMode"] != "native_rate") {
                            live["reason"] = "set_failed"
                        }
                        return MixerApplyResult(
                            activeBitPerfect = false,
                            activeNativeRate = live["mixerMode"] == "native_rate",
                            status = live,
                            wroteMixer = true,
                        )
                    }
                }
                val wrote = if (hasPreferred(audio, attrs, device)) {
                    clearPreferred(audio, attrs, device)
                    true
                } else {
                    false
                }
                return MixerApplyResult(
                    activeBitPerfect = false,
                    activeNativeRate = false,
                    status = queryStatus(
                        audio,
                        attrs,
                        device,
                        isCarMode = false,
                        mediaTekCaution = mediaTekCaution,
                    ),
                    wroteMixer = wrote,
                )
            }

            val chosen = selectMixer(bitPerfectCandidates, requestedRate, reqEnc)
                ?: return MixerApplyResult(
                    activeBitPerfect = false,
                    activeNativeRate = false,
                    status = queryStatus(
                        audio,
                        attrs,
                        device,
                        isCarMode = false,
                        mediaTekCaution = mediaTekCaution,
                    ),
                    wroteMixer = false,
                )
            val ok = try {
                audio.setPreferredMixerAttributes(attrs, device, chosen)
            } catch (_: SecurityException) {
                val live = queryStatus(
                    audio,
                    attrs,
                    device,
                    isCarMode = false,
                    mediaTekCaution = mediaTekCaution,
                ).toMutableMap()
                if (live["reason"] == null) {
                    live["reason"] = "permission_denied"
                }
                return MixerApplyResult(
                    activeBitPerfect = live["active"] == true,
                    activeNativeRate = live["mixerMode"] == "native_rate",
                    status = live,
                    wroteMixer = true,
                )
            } catch (_: Exception) {
                val live = queryStatus(
                    audio,
                    attrs,
                    device,
                    isCarMode = false,
                    mediaTekCaution = mediaTekCaution,
                ).toMutableMap()
                if (live["reason"] == null) {
                    live["reason"] = "set_failed"
                }
                return MixerApplyResult(
                    activeBitPerfect = live["active"] == true,
                    activeNativeRate = live["mixerMode"] == "native_rate",
                    status = live,
                    wroteMixer = true,
                )
            } catch (_: LinkageError) {
                val live = queryStatus(
                    audio,
                    attrs,
                    device,
                    isCarMode = false,
                    mediaTekCaution = mediaTekCaution,
                ).toMutableMap()
                if (live["reason"] == null) {
                    live["reason"] = "set_failed"
                }
                return MixerApplyResult(
                    activeBitPerfect = live["active"] == true,
                    activeNativeRate = live["mixerMode"] == "native_rate",
                    status = live,
                    wroteMixer = true,
                )
            }
            val live = queryStatus(
                audio,
                attrs,
                device,
                isCarMode = false,
                mediaTekCaution = mediaTekCaution,
            ).toMutableMap()
            if ((!ok || live["active"] != true) && live["reason"] == null) {
                live["reason"] = "set_failed"
            }
            return MixerApplyResult(
                activeBitPerfect = live["active"] == true,
                activeNativeRate = live["mixerMode"] == "native_rate",
                status = live,
                wroteMixer = true,
            )
        }
    }

    private companion object {
        const val MIXER_DEBOUNCE_MS = 600L
        const val DEVICE_CHANGE_DEBOUNCE_MS = 300L
        val MEDIATEK_REGEX = Regex("mediatek|mtk|\\bmt\\d{4}", RegexOption.IGNORE_CASE)

        fun parseSafeIntArg(raw: Any?): Int? = when (raw) {
            is Int -> raw
            is Long -> if (raw in Int.MIN_VALUE..Int.MAX_VALUE) raw.toInt() else null
            is Double -> if (
                raw.isFinite() &&
                raw >= Int.MIN_VALUE.toDouble() &&
                raw <= Int.MAX_VALUE.toDouble() &&
                raw % 1.0 == 0.0
            ) {
                raw.toInt()
            } else {
                null
            }
            is Float -> parseSafeIntArg(raw.toDouble())
            is Short -> raw.toInt()
            is Byte -> raw.toInt()
            else -> null
        }

        fun baseUsbStatusMap(
            apiSupported: Boolean,
            deviceConnected: Boolean,
            supported: Boolean = false,
            active: Boolean = false,
            mixerMode: String = "none",
            nativeRateSupported: Boolean = false,
            isCarMode: Boolean = false,
            mediaTekCaution: Boolean = false,
            deviceId: Int? = null,
            deviceName: String? = null,
            supportedSampleRates: List<Int> = emptyList(),
            supportedEncodings: List<String> = emptyList(),
            reason: String? = null,
        ): Map<String, Any?> = mapOf(
            "apiSupported" to apiSupported,
            "deviceConnected" to deviceConnected,
            "supported" to supported,
            "active" to active,
            "mixerMode" to mixerMode,
            "nativeRateSupported" to nativeRateSupported,
            "isCarMode" to isCarMode,
            "mediaTekCaution" to mediaTekCaution,
            "deviceId" to deviceId,
            "deviceName" to deviceName,
            "sampleRate" to null,
            "encoding" to null,
            "encodingCode" to null,
            "supportedSampleRates" to supportedSampleRates,
            "supportedEncodings" to supportedEncodings,
            "reason" to reason,
        )
    }

    private fun detectBudsPro3(audio: AudioManager): Map<String, Any?> {
        val btTypes = buildSet {
            add(AudioDeviceInfo.TYPE_BLUETOOTH_A2DP)
            if (Build.VERSION.SDK_INT >= 31) {
                add(AudioDeviceInfo.TYPE_BLE_HEADSET)
                add(AudioDeviceInfo.TYPE_BLE_SPEAKER)
            }
            if (Build.VERSION.SDK_INT >= 33) {
                add(AudioDeviceInfo.TYPE_BLE_BROADCAST)
            }
        }
        val outputs = audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
        for (device in outputs) {
            if (!btTypes.contains(device.type)) continue
            val name = device.productName?.toString()?.trim().orEmpty()
            val lower = name.lowercase()
            if (lower.contains("buds pro 3") || lower.contains("oneplus buds")) {
                return mapOf("connected" to true, "name" to name)
            }
        }
        return mapOf("connected" to false, "name" to null)
    }

    private fun detectAudioRoute(audio: AudioManager): Map<String, Any?> {
        val outputs: List<AudioDeviceInfo> = if (Build.VERSION.SDK_INT >= 33) {
            runCatching {
                val music = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build()
                audio.getAudioDevicesForAttributes(music)
            }.getOrNull()?.takeIf { it.isNotEmpty() }
                ?: audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).toList()
        } else {
            audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).toList()
        }
        val usbTypes = buildSet {
            add(AudioDeviceInfo.TYPE_USB_DEVICE)
            if (Build.VERSION.SDK_INT >= 26) {
                add(AudioDeviceInfo.TYPE_USB_HEADSET)
            }
        }
        val btTypes = buildSet {
            add(AudioDeviceInfo.TYPE_BLUETOOTH_A2DP)
            if (Build.VERSION.SDK_INT >= 31) {
                add(AudioDeviceInfo.TYPE_BLE_HEADSET)
                add(AudioDeviceInfo.TYPE_BLE_SPEAKER)
            }
            if (Build.VERSION.SDK_INT >= 33) {
                add(AudioDeviceInfo.TYPE_BLE_BROADCAST)
            }
        }
        val wiredTypes = setOf(
            AudioDeviceInfo.TYPE_WIRED_HEADSET,
            AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
            AudioDeviceInfo.TYPE_LINE_ANALOG,
            AudioDeviceInfo.TYPE_LINE_DIGITAL,
        )

        outputs.firstOrNull { usbTypes.contains(it.type) }?.let { dev ->
            val name = dev.productName?.toString()?.trim().takeIf { !it.isNullOrEmpty() }
            return mapOf("kind" to "usb", "name" to name)
        }
        outputs.firstOrNull { btTypes.contains(it.type) }?.let { dev ->
            val name = dev.productName?.toString()?.trim().takeIf { !it.isNullOrEmpty() }
            return mapOf("kind" to "bluetooth", "name" to name)
        }
        outputs.firstOrNull { wiredTypes.contains(it.type) }?.let { dev ->
            val name = dev.productName?.toString()?.trim().takeIf { !it.isNullOrEmpty() }
            return mapOf("kind" to "wired", "name" to name)
        }
        if (outputs.any { it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER }) {
            return mapOf("kind" to "speaker", "name" to null)
        }
        return mapOf("kind" to "unknown", "name" to null)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        receive(intent)
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!downloadStorage.onActivityResult(requestCode, resultCode, data)) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    @Suppress("DEPRECATION")
    private fun receive(intent: Intent?) {
        if (intent == null) return
        if (intent.getBooleanExtra("ls.bloomee.imports.received", false)) return
        intent.putExtra("ls.bloomee.imports.received", true)
        val uris: List<Uri> = when (intent.action) {
            Intent.ACTION_VIEW -> listOfNotNull(intent.data)
            Intent.ACTION_SEND -> listOfNotNull(intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
            Intent.ACTION_SEND_MULTIPLE -> intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM) ?: emptyList()
            else -> emptyList()
        }
        if (uris.isEmpty() && intent.action == Intent.ACTION_SEND) {
            intent.getStringExtra(Intent.EXTRA_TEXT)?.let {
                sharedTexts.add(it)
                channel?.invokeMethod("available", null)
            }
        }
        for (uri in uris) {
            if (uri.scheme != "content" && uri.scheme != "file") continue
            io.execute {
                val dir = File(cacheDir, "bloomee_import_${UUID.randomUUID()}")
                try {
                    dir.mkdirs()
                    val displayName = runCatching {
                        contentResolver.query(uri, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                            if (it.moveToFirst()) it.getString(0) else null
                        }
                    }.getOrNull() ?: uri.lastPathSegment ?: "document.json"
                    val safe = displayName.substringAfterLast('/').replace(Regex("[<>:\"/\\\\|?*\\p{Cntrl}]"), "_")
                    val file = File(dir, if (safe.isBlank() || safe == "." || safe == "..") "document.json" else safe)
                    contentResolver.openInputStream(uri)?.use { input ->
                        file.outputStream().use { output ->
                            val buffer = ByteArray(64 * 1024)
                            var total = 0L
                            while (true) {
                                val read = input.read(buffer)
                                if (read < 0) break
                                total += read
                                require(total <= 256L * 1024 * 1024) { "Document exceeds 256 MB" }
                                output.write(buffer, 0, read)
                            }
                            output.fd.sync()
                        }
                    } ?: error("Document provider did not supply a readable stream")
                    File(dir, ".pending").outputStream().use {
                        it.write(byteArrayOf(49))
                        it.fd.sync()
                    }
                    main.post { channel?.invokeMethod("available", null) }
                } catch (error: Exception) {
                    dir.deleteRecursively()
                    errors.add(error.message ?: "Could not read document")
                    main.post { channel?.invokeMethod("available", null) }
                }
            }
        }
    }
}
