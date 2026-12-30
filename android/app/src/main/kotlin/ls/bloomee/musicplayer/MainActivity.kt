package ls.bloomee.musicplayer

import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.os.Build
import android.net.Uri
import android.os.Handler
import android.os.Looper
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.ConcurrentLinkedQueue

/** Consume document URIs while their grants are valid; Flutter receives private files. */
class MainActivity : AudioServiceActivity() {
    private val downloadStorage by lazy { DownloadStorage(this) }
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    private var budsChannel: MethodChannel? = null
    private var audioDeviceCallback: AudioDeviceCallback? = null
    private var audioManagerRef: AudioManager? = null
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
        audioDeviceCallback?.let { runCatching { audio.unregisterAudioDeviceCallback(it) } }
        val callback = object : AudioDeviceCallback() {
            override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>?) {
                main.post { budsChannel?.invokeMethod("changed", detectBudsPro3(audio)) }
            }
            override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>?) {
                main.post { budsChannel?.invokeMethod("changed", detectBudsPro3(audio)) }
            }
        }
        audioDeviceCallback = callback
        audio.registerAudioDeviceCallback(callback, main)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ls.bloomee/spatial")
            .setMethodCallHandler { call, result ->
                if (call.method == "openBluetooth") {
                    val opened = runCatching {
                        applicationContext.startActivity(
                            Intent(android.provider.Settings.ACTION_BLUETOOTH_SETTINGS)
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        )
                    }.isSuccess
                    result.success(opened)
                } else if (call.method == "audioRoute") {
                    val route = runCatching { detectAudioRoute(audio) }
                        .getOrElse { mapOf("kind" to "unknown", "name" to null) }
                    result.success(route)
                } else if (call.method != "status") {
                    result.notImplemented()
                } else if (Build.VERSION.SDK_INT < 33) {
                    result.success(mapOf("ready" to false, "tracker" to false))
                } else {
                    val spatializer = audio.spatializer
                    val music = AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build()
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

    override fun onDestroy() {
        audioDeviceCallback?.let { cb ->
            audioManagerRef?.let { mgr -> runCatching { mgr.unregisterAudioDeviceCallback(cb) } }
        }
        audioDeviceCallback = null
        super.onDestroy()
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
