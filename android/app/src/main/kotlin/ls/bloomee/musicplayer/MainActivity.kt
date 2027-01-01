package ls.bloomee.musicplayer

import android.content.Intent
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
                    if (addedDevices?.any { isUsbOutputDevice(it) } == true) {
                        val channel = spatialChannel ?: return@post
                        channel.invokeMethod(
                            "usbBitPerfectChanged",
                            usbBitPerfectStatus(audio),
                        )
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
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                                UsbBitPerfectApi34.clearPreferred(audio, attrs, dev)
                            }
                            if (activeUsbBitPerfectDeviceId == dev.id) {
                                activeUsbBitPerfectDeviceId = null
                            }
                        }
                        val channel = spatialChannel ?: return@post
                        channel.invokeMethod(
                            "usbBitPerfectChanged",
                            usbBitPerfectStatus(audio),
                        )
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
            ) { device, isBitPerfect ->
                val channel = spatialChannel ?: return@registerListener
                if (!isBitPerfect && activeUsbBitPerfectDeviceId == device.id) {
                    activeUsbBitPerfectDeviceId = null
                } else if (isBitPerfect && isUsbOutputDevice(device)) {
                    activeUsbBitPerfectDeviceId = device.id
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
        val candidates = if (preferredOutputs.isNotEmpty()) preferredOutputs else allOutputs
        val trackedId = activeUsbBitPerfectDeviceId
        if (trackedId != null) {
            candidates.firstOrNull { it.id == trackedId }?.let { return it }
            allOutputs.firstOrNull { it.id == trackedId }?.let { return it }
        }
        return candidates.firstOrNull()
    }

    private fun usbBitPerfectStatus(audio: AudioManager): Map<String, Any?> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            return baseUsbStatusMap(
                apiSupported = false,
                deviceConnected = false,
                reason = "api_unsupported",
            )
        }
        val device = findUsbOutputDevice(audio)
        val status = UsbBitPerfectApi34.queryStatus(audio, mediaAttributes(), device)
        val isActive = status["active"] == true
        if (isActive && device != null) {
            activeUsbBitPerfectDeviceId = device.id
        } else if (!isActive && (device == null || device.id == activeUsbBitPerfectDeviceId)) {
            activeUsbBitPerfectDeviceId = null
        }
        return status
    }

    private fun setUsbBitPerfect(
        audio: AudioManager,
        enabled: Boolean,
        requestedRate: Int?,
        requestedEncoding: String?,
        requestedEncodingCode: Int?,
    ): Map<String, Any?> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            return baseUsbStatusMap(
                apiSupported = false,
                deviceConnected = false,
                reason = "api_unsupported",
            )
        }
        val attrs = mediaAttributes()
        if (!enabled) {
            var clearReason: String? = null
            val outputs = runCatching {
                audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).filter { isUsbOutputDevice(it) }
            }.getOrElse { emptyList() }
            for (dev in outputs) {
                val err = UsbBitPerfectApi34.clearPreferred(audio, attrs, dev)
                if (err == "permission_denied") {
                    clearReason = err
                } else if (err != null && clearReason == null) {
                    clearReason = err
                }
            }
            activeUsbBitPerfectDeviceId = null
            val live = usbBitPerfectStatus(audio).toMutableMap()
            if (clearReason != null &&
                live["reason"] == null &&
                (clearReason == "permission_denied" || live["active"] == true)
            ) {
                live["reason"] = clearReason
            }
            return live
        }
        val device = findUsbOutputDevice(audio)
        val (reallyActive, status) = UsbBitPerfectApi34.setBitPerfect(
            audio = audio,
            attrs = attrs,
            device = device,
            requestedRate = requestedRate,
            requestedEncodingKey = requestedEncoding,
            requestedEncodingCode = requestedEncodingCode,
        )
        activeUsbBitPerfectDeviceId = if (reallyActive && device != null) device.id else null
        return status
    }

    @RequiresApi(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
    private object UsbBitPerfectApi34 {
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
            onChanged: (device: AudioDeviceInfo, isBitPerfect: Boolean) -> Unit,
        ): Any? {
            val listener = AudioManager.OnPreferredMixerAttributesChangedListener { changedAttrs, device, mixer ->
                if (changedAttrs == null ||
                    changedAttrs.usage != attrs.usage ||
                    changedAttrs.contentType != attrs.contentType
                ) {
                    return@OnPreferredMixerAttributesChangedListener
                }
                val isBitPerfect = mixer != null &&
                    mixer.mixerBehavior == AudioMixerAttributes.MIXER_BEHAVIOR_BIT_PERFECT
                onChanged(device, isBitPerfect)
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
        ): Map<String, Any?> {
            if (device == null) {
                return baseUsbStatusMap(
                    apiSupported = true,
                    deviceConnected = false,
                    reason = "no_usb_dac",
                )
            }
            val deviceName = device.productName?.toString()?.trim()?.takeIf { it.isNotEmpty() }
            val supportedList: List<AudioMixerAttributes> = try {
                audio.getSupportedMixerAttributes(device)
                    .filter { it.mixerBehavior == AudioMixerAttributes.MIXER_BEHAVIOR_BIT_PERFECT }
            } catch (_: SecurityException) {
                return baseUsbStatusMap(
                    apiSupported = true,
                    deviceConnected = true,
                    deviceId = device.id,
                    deviceName = deviceName,
                    reason = "permission_denied",
                )
            } catch (_: Exception) {
                return baseUsbStatusMap(
                    apiSupported = true,
                    deviceConnected = true,
                    deviceId = device.id,
                    deviceName = deviceName,
                    reason = "query_failed",
                )
            } catch (_: LinkageError) {
                return baseUsbStatusMap(
                    apiSupported = true,
                    deviceConnected = true,
                    deviceId = device.id,
                    deviceName = deviceName,
                    reason = "query_failed",
                )
            }
            if (supportedList.isEmpty()) {
                return baseUsbStatusMap(
                    apiSupported = true,
                    deviceConnected = true,
                    deviceId = device.id,
                    deviceName = deviceName,
                    reason = "hal_unsupported",
                )
            }
            val rates = supportedList
                .mapNotNull { it.format.sampleRate.takeIf { r -> r > 0 } }
                .distinct()
                .sorted()
            val encodings = supportedList
                .map { encodingToKey(it.format.encoding) }
                .filter { it != "unknown" }
                .distinct()
            val preferred: AudioMixerAttributes? = try {
                audio.getPreferredMixerAttributes(attrs, device)
            } catch (_: SecurityException) {
                return baseUsbStatusMap(
                    apiSupported = true,
                    deviceConnected = true,
                    supported = true,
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
                    supported = true,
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
                    supported = true,
                    deviceId = device.id,
                    deviceName = deviceName,
                    supportedSampleRates = rates,
                    supportedEncodings = encodings,
                    reason = "query_failed",
                )
            }
            val isActive = preferred != null &&
                preferred.mixerBehavior == AudioMixerAttributes.MIXER_BEHAVIOR_BIT_PERFECT
            val activeFormat = if (isActive) preferred?.format else null
            return mapOf(
                "apiSupported" to true,
                "deviceConnected" to true,
                "supported" to true,
                "active" to isActive,
                "deviceId" to device.id,
                "deviceName" to deviceName,
                "sampleRate" to activeFormat?.sampleRate?.takeIf { it > 0 },
                "encoding" to activeFormat?.let { encodingToKey(it.encoding) },
                "encodingCode" to activeFormat?.encoding,
                "supportedSampleRates" to rates,
                "supportedEncodings" to encodings,
                "reason" to null,
            )
        }

        fun setBitPerfect(
            audio: AudioManager,
            attrs: AudioAttributes,
            device: AudioDeviceInfo?,
            requestedRate: Int?,
            requestedEncodingKey: String?,
            requestedEncodingCode: Int?,
        ): Pair<Boolean, Map<String, Any?>> {
            if (device == null) {
                return Pair(false, queryStatus(audio, attrs, null))
            }
            val deviceName = device.productName?.toString()?.trim()?.takeIf { it.isNotEmpty() }
            val candidates: List<AudioMixerAttributes> = try {
                audio.getSupportedMixerAttributes(device)
                    .filter { it.mixerBehavior == AudioMixerAttributes.MIXER_BEHAVIOR_BIT_PERFECT }
            } catch (_: SecurityException) {
                return Pair(
                    false,
                    baseUsbStatusMap(
                        apiSupported = true,
                        deviceConnected = true,
                        deviceId = device.id,
                        deviceName = deviceName,
                        reason = "permission_denied",
                    ),
                )
            } catch (_: Exception) {
                return Pair(
                    false,
                    baseUsbStatusMap(
                        apiSupported = true,
                        deviceConnected = true,
                        deviceId = device.id,
                        deviceName = deviceName,
                        reason = "query_failed",
                    ),
                )
            } catch (_: LinkageError) {
                return Pair(
                    false,
                    baseUsbStatusMap(
                        apiSupported = true,
                        deviceConnected = true,
                        deviceId = device.id,
                        deviceName = deviceName,
                        reason = "query_failed",
                    ),
                )
            }
            if (candidates.isEmpty()) {
                clearPreferred(audio, attrs, device)
                return Pair(false, queryStatus(audio, attrs, device))
            }
            val reqEnc = requestedEncodingCode ?: keyToEncoding(requestedEncodingKey)
            val chosen = selectMixer(candidates, requestedRate, reqEnc)
                ?: return Pair(false, queryStatus(audio, attrs, device))
            val ok = try {
                audio.setPreferredMixerAttributes(attrs, device, chosen)
            } catch (_: SecurityException) {
                val live = queryStatus(audio, attrs, device).toMutableMap()
                if (live["reason"] == null) {
                    live["reason"] = "permission_denied"
                }
                return Pair(live["active"] == true, live)
            } catch (_: Exception) {
                val live = queryStatus(audio, attrs, device).toMutableMap()
                if (live["reason"] == null) {
                    live["reason"] = "set_failed"
                }
                return Pair(live["active"] == true, live)
            } catch (_: LinkageError) {
                val live = queryStatus(audio, attrs, device).toMutableMap()
                if (live["reason"] == null) {
                    live["reason"] = "set_failed"
                }
                return Pair(live["active"] == true, live)
            }
            val live = queryStatus(audio, attrs, device).toMutableMap()
            if ((!ok || live["active"] != true) && live["reason"] == null) {
                live["reason"] = "set_failed"
            }
            return Pair(live["active"] == true, live)
        }
    }

    private companion object {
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
