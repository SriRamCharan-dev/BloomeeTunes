import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum AudioRouteKind {
  bluetooth,
  usb,
  wired,
  speaker,
  unknown;

  static AudioRouteKind fromKey(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'bluetooth':
        return AudioRouteKind.bluetooth;
      case 'usb':
        return AudioRouteKind.usb;
      case 'wired':
        return AudioRouteKind.wired;
      case 'speaker':
        return AudioRouteKind.speaker;
      default:
        return AudioRouteKind.unknown;
    }
  }
}

/// Honest read-only snapshot of the active Android audio output route.
/// Does not invent Bluetooth codec names that public Android APIs omit.
@immutable
class AudioRouteInfo {
  final AudioRouteKind kind;
  final String? name;

  const AudioRouteInfo({
    this.kind = AudioRouteKind.unknown,
    this.name,
  });

  static const unknown = AudioRouteInfo();

  bool get isLossyWireless => kind == AudioRouteKind.bluetooth;

  String get label {
    final cleanName = name?.trim();
    final hasName = cleanName != null && cleanName.isNotEmpty;
    return switch (kind) {
      AudioRouteKind.bluetooth =>
        hasName ? 'Bluetooth ($cleanName)' : 'Bluetooth audio',
      AudioRouteKind.usb => hasName ? 'USB DAC ($cleanName)' : 'USB audio',
      AudioRouteKind.wired =>
        hasName ? 'Wired ($cleanName)' : 'Wired headphones',
      AudioRouteKind.speaker => 'Built-in speaker',
      AudioRouteKind.unknown => 'Unavailable',
    };
  }

  static const int _maxNameLength = 128;
  static final _oscEscapePattern =
      RegExp(r'\x1B\][^\x07\x1B]*(?:\x07|\x1B\\|(?=\x1B)|$)');
  static final _ansiEscapePattern = RegExp(r'\x1B\[[0-?]*[ -/]*[@-~]');
  static final _invisibleFormatPattern =
      RegExp(r'[\u200B-\u200F\u202A-\u202E\u2066-\u2069]+');
  static final _controlCharPattern = RegExp(r'[\x00-\x1F\x7F-\x9F]+');
  static final _whitespaceRunPattern = RegExp(r'\s+');

  static String? _sanitizeName(String raw) {
    var cleaned = raw
        .replaceAll(_oscEscapePattern, '')
        .replaceAll(_ansiEscapePattern, '')
        .replaceAll(_invisibleFormatPattern, '')
        .replaceAll(_controlCharPattern, ' ')
        .replaceAll(_whitespaceRunPattern, ' ')
        .trim();
    if (cleaned.isEmpty) return null;
    if (cleaned.length > _maxNameLength) {
      var end = _maxNameLength;
      final last = cleaned.codeUnitAt(end - 1);
      if (last >= 0xD800 && last <= 0xDBFF) {
        end -= 1;
      }
      cleaned = cleaned.substring(0, end).trim();
    }
    return cleaned.isNotEmpty ? cleaned : null;
  }

  static AudioRouteInfo fromMap(Map<Object?, Object?>? map) {
    if (map == null) return AudioRouteInfo.unknown;
    final rawKind = map['kind'];
    final kind = AudioRouteKind.fromKey(rawKind is String ? rawKind : null);
    final rawName = map['name'];
    final name = rawName is String ? _sanitizeName(rawName) : null;
    return AudioRouteInfo(kind: kind, name: name);
  }
}

/// Honest snapshot of Android 14+ (API 34) USB bit-perfect mixer capability
/// and active state. Never claims bit-perfect delivery unless Android reports
/// `MIXER_BEHAVIOR_BIT_PERFECT` active on a connected USB output device.
/// `MIXER_BEHAVIOR_DEFAULT` (`mixerMode == 'native_rate'`) never sets `active`
/// or `isEngaged` and must never bypass DSP/EQ/ReplayGain/crossfade.
@immutable
class UsbBitPerfectStatus {
  final bool apiSupported;
  final bool deviceConnected;
  final bool supported;
  final bool active;
  final String mixerMode;
  final bool nativeRateSupported;
  final bool isCarMode;
  final bool mediaTekCaution;
  final int? deviceId;
  final String? deviceName;
  final int? sampleRate;
  final String? encoding;
  final List<int> supportedSampleRates;
  final List<String> supportedEncodings;
  final String? reason;

  const UsbBitPerfectStatus({
    this.apiSupported = false,
    this.deviceConnected = false,
    this.supported = false,
    this.active = false,
    this.mixerMode = 'none',
    this.nativeRateSupported = false,
    this.isCarMode = false,
    this.mediaTekCaution = false,
    this.deviceId,
    this.deviceName,
    this.sampleRate,
    this.encoding,
    this.supportedSampleRates = const [],
    this.supportedEncodings = const [],
    this.reason,
  });

  static const unsupported = UsbBitPerfectStatus();

  /// True strictly when `MIXER_BEHAVIOR_BIT_PERFECT` is active on a connected
  /// supported USB DAC. `native_rate` (`MIXER_BEHAVIOR_DEFAULT`) never engages
  /// DSP bypass.
  bool get isEngaged =>
      apiSupported &&
      deviceConnected &&
      supported &&
      active &&
      mixerMode != 'native_rate';

  /// True when Android reports a `MIXER_BEHAVIOR_DEFAULT` native sample-rate
  /// mixer configuration without bit-perfect bypass.
  bool get isNativeRateActive =>
      apiSupported &&
      deviceConnected &&
      !isEngaged &&
      mixerMode == 'native_rate';

  String? get mediaTekCautionLabel => mediaTekCaution
      ? 'MediaTek device: rapid USB switching is throttled'
      : null;

  static String? _formatSampleRate(int? hz) {
    if (hz == null || hz <= 0) return null;
    if (hz % 1000 == 0) return '${hz ~/ 1000} kHz';
    final khz = hz / 1000.0;
    final formatted = khz == khz.roundToDouble()
        ? khz.toStringAsFixed(0)
        : khz.toStringAsFixed(1);
    return '$formatted kHz';
  }

  static String? _formatEncoding(String? key) => switch (key) {
        'pcm_16bit' => '16-bit PCM',
        'pcm_24bit_packed' => '24-bit PCM',
        'pcm_32bit' => '32-bit PCM',
        'pcm_float' => '32-bit float',
        _ => null,
      };

  String get statusLabel {
    if (!apiSupported) return 'Requires Android 14 (API 34) or newer';
    if (isCarMode || reason == 'car_mode_blocked') {
      if (isEngaged) {
        final rate = _formatSampleRate(sampleRate);
        final at = rate != null ? ' at $rate' : '';
        return 'Active$at · Android Auto active (could not disable)';
      }
      return 'Android Auto / Car Mode active — USB direct mode paused';
    }
    if (reason == 'permission_denied') {
      if (isEngaged) {
        final rate = _formatSampleRate(sampleRate);
        final enc = _formatEncoding(encoding);
        if (rate != null && enc != null) {
          return 'Active at $rate ($enc) · Could not turn off (permission unavailable)';
        }
        if (rate != null) {
          return 'Active at $rate · Could not turn off (permission unavailable)';
        }
        return 'Bit-perfect mixer active · Could not turn off (permission unavailable)';
      }
      return 'Audio mixer permission unavailable';
    }
    if (reason == 'throttled') {
      if (isEngaged) {
        final rate = _formatSampleRate(sampleRate);
        final at = rate != null ? ' at $rate' : '';
        return 'Active$at · Rapid USB switching throttled';
      }
      if (isNativeRateActive) {
        final rate = _formatSampleRate(sampleRate);
        final rateText = rate != null
            ? 'Native $rate mixer active'
            : 'Native-rate mixer active';
        return '$rateText · Rapid USB switching throttled';
      }
      return 'Rapid USB switching throttled — try again shortly';
    }
    if (!deviceConnected) return 'No bit-perfect USB DAC detected';
    if (isNativeRateActive) {
      final rate = _formatSampleRate(sampleRate);
      final prefix = supported ? 'Bit-perfect off' : 'Bit-perfect unsupported';
      return rate != null
          ? '$prefix · Native $rate mixer active'
          : '$prefix · Native-rate mixer active';
    }
    if (!supported) {
      if (reason == 'query_failed')
        return 'Could not query USB DAC mixer modes';
      if (reason == 'set_failed') {
        return 'USB DAC refused native-rate mixer mode';
      }
      return nativeRateSupported
          ? "Not supported by this device's audio HAL · Native-rate fallback available"
          : "Not supported by this device's audio HAL";
    }
    if (isEngaged) {
      final rate = _formatSampleRate(sampleRate);
      final enc = _formatEncoding(encoding);
      final name =
          deviceName != null && deviceName!.isNotEmpty ? ' · $deviceName' : '';
      if (rate != null && enc != null) {
        return 'Active at $rate ($enc)$name';
      }
      if (rate != null) return 'Active at $rate$name';
      return 'Bit-perfect mixer active$name';
    }
    if (reason == 'set_failed') return 'USB DAC refused bit-perfect mode';
    if (reason == 'query_failed') return 'Could not query USB DAC mixer modes';
    return deviceName != null && deviceName!.isNotEmpty
        ? 'USB DAC ready ($deviceName) · Bit-perfect off'
        : 'USB DAC ready · Bit-perfect off';
  }

  static UsbBitPerfectStatus fromMap(Map<Object?, Object?>? map) {
    if (map == null) return UsbBitPerfectStatus.unsupported;
    final apiSupported = map['apiSupported'] == true;
    final deviceConnected = map['deviceConnected'] == true;
    final supported =
        apiSupported && deviceConnected && map['supported'] == true;
    final nativeRateSupported =
        apiSupported && deviceConnected && map['nativeRateSupported'] == true;
    final isCarMode = map['isCarMode'] == true;
    final mediaTekCaution = map['mediaTekCaution'] == true;

    final rawMixerMode = map['mixerMode'];
    final sanitizedMixerMode = rawMixerMode is String
        ? AudioRouteInfo._sanitizeName(rawMixerMode.toLowerCase())
        : null;
    final rawActive = map['active'] == true;

    final String parsedMode;
    if (sanitizedMixerMode == 'bit_perfect' ||
        sanitizedMixerMode == 'native_rate' ||
        sanitizedMixerMode == 'none') {
      parsedMode = sanitizedMixerMode!;
    } else if (rawMixerMode == null) {
      // Backwards compatibility with older Phase 3 maps omitting mixerMode.
      parsedMode = (supported && rawActive) ? 'bit_perfect' : 'none';
    } else {
      parsedMode = 'none';
    }

    // Never report active=true or trigger DSP bypass on MIXER_BEHAVIOR_DEFAULT
    // ('native_rate') or unrecognized/none modes.
    final active = supported && rawActive && parsedMode == 'bit_perfect';
    final effectiveMixerMode = !apiSupported || !deviceConnected
        ? 'none'
        : (parsedMode == 'bit_perfect' && !active)
            ? 'none'
            : parsedMode;

    final rawDeviceId = map['deviceId'];
    final deviceId = rawDeviceId is int ? rawDeviceId : null;

    final rawDeviceName = map['deviceName'];
    final deviceName = rawDeviceName is String
        ? AudioRouteInfo._sanitizeName(rawDeviceName)
        : null;

    final rawSampleRate = map['sampleRate'];
    final sampleRate =
        rawSampleRate is int && rawSampleRate > 0 ? rawSampleRate : null;

    final rawEncoding = map['encoding'];
    final encoding = rawEncoding is String
        ? AudioRouteInfo._sanitizeName(rawEncoding.toLowerCase())
        : null;

    final rawRates = map['supportedSampleRates'];
    final rates = <int>{};
    if (rawRates is List<Object?>) {
      for (final item in rawRates) {
        if (item is int && item > 0) rates.add(item);
      }
    }
    final sortedRates = rates.toList()..sort();

    final rawEncodings = map['supportedEncodings'];
    final encodings = <String>{};
    if (rawEncodings is List<Object?>) {
      for (final item in rawEncodings) {
        if (item is String) {
          final clean = AudioRouteInfo._sanitizeName(item.toLowerCase());
          if (clean != null) encodings.add(clean);
        }
      }
    }

    final rawReason = map['reason'];
    final reason = rawReason is String
        ? AudioRouteInfo._sanitizeName(rawReason.toLowerCase())
        : null;

    final retainFormat = active || effectiveMixerMode == 'native_rate';
    final retainCapabilities = supported || nativeRateSupported;

    return UsbBitPerfectStatus(
      apiSupported: apiSupported,
      deviceConnected: deviceConnected,
      supported: supported,
      active: active,
      mixerMode: effectiveMixerMode,
      nativeRateSupported: nativeRateSupported,
      isCarMode: isCarMode,
      mediaTekCaution: mediaTekCaution,
      deviceId: deviceId,
      deviceName: deviceName,
      sampleRate: retainFormat ? sampleRate : null,
      encoding: retainFormat ? encoding : null,
      supportedSampleRates:
          retainCapabilities ? List<int>.unmodifiable(sortedRates) : const [],
      supportedEncodings: retainCapabilities
          ? List<String>.unmodifiable(encodings.toList())
          : const [],
      reason: reason,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UsbBitPerfectStatus &&
          other.apiSupported == apiSupported &&
          other.deviceConnected == deviceConnected &&
          other.supported == supported &&
          other.active == active &&
          other.mixerMode == mixerMode &&
          other.nativeRateSupported == nativeRateSupported &&
          other.isCarMode == isCarMode &&
          other.mediaTekCaution == mediaTekCaution &&
          other.deviceId == deviceId &&
          other.deviceName == deviceName &&
          other.sampleRate == sampleRate &&
          other.encoding == encoding &&
          listEquals(other.supportedSampleRates, supportedSampleRates) &&
          listEquals(other.supportedEncodings, supportedEncodings) &&
          other.reason == reason;

  @override
  int get hashCode => Object.hash(
        apiSupported,
        deviceConnected,
        supported,
        active,
        mixerMode,
        nativeRateSupported,
        isCarMode,
        mediaTekCaution,
        deviceId,
        deviceName,
        sampleRate,
        encoding,
        Object.hashAll(supportedSampleRates),
        Object.hashAll(supportedEncodings),
        reason,
      );
}

class AndroidSpatial {
  static const _channel = MethodChannel('ls.bloomee/spatial');

  static Future<bool> openBluetoothSettings() async {
    try {
      return await _channel.invokeMethod<bool>('openBluetooth') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<({bool ready, bool tracker})> status() async {
    try {
      final data = await _channel.invokeMapMethod<String, bool>('status');
      return (ready: data?['ready'] == true, tracker: data?['tracker'] == true);
    } on PlatformException {
      return (ready: false, tracker: false);
    } on MissingPluginException {
      return (ready: false, tracker: false);
    }
  }

  static Future<AudioRouteInfo> audioRoute() async {
    try {
      final raw = await _channel.invokeMethod<Object?>('audioRoute');
      if (raw is! Map<Object?, Object?>) return AudioRouteInfo.unknown;
      return AudioRouteInfo.fromMap(raw);
    } on PlatformException {
      return AudioRouteInfo.unknown;
    } on MissingPluginException {
      return AudioRouteInfo.unknown;
    } on FormatException {
      return AudioRouteInfo.unknown;
    } on TypeError {
      return AudioRouteInfo.unknown;
    }
  }

  static Future<UsbBitPerfectStatus> usbBitPerfectStatus() async {
    try {
      final raw = await _channel.invokeMethod<Object?>('usbBitPerfectStatus');
      if (raw is! Map<Object?, Object?>) return UsbBitPerfectStatus.unsupported;
      return UsbBitPerfectStatus.fromMap(raw);
    } on PlatformException {
      return UsbBitPerfectStatus.unsupported;
    } on MissingPluginException {
      return UsbBitPerfectStatus.unsupported;
    } on FormatException {
      return UsbBitPerfectStatus.unsupported;
    } on TypeError {
      return UsbBitPerfectStatus.unsupported;
    }
  }

  static Future<UsbBitPerfectStatus> setUsbBitPerfect({
    required bool enabled,
    int? sampleRate,
    int? channels,
    String? encoding,
  }) async {
    try {
      final args = <String, Object?>{
        'enabled': enabled,
        if (channels != null) 'channels': channels,
        if (sampleRate != null && sampleRate > 0) 'sampleRate': sampleRate,
        if (encoding != null && encoding.trim().isNotEmpty)
          'encoding': encoding.trim().toLowerCase(),
      };
      final raw =
          await _channel.invokeMethod<Object?>('setUsbBitPerfect', args);
      if (raw is! Map<Object?, Object?>) return UsbBitPerfectStatus.unsupported;
      return UsbBitPerfectStatus.fromMap(raw);
    } on PlatformException {
      return UsbBitPerfectStatus.unsupported;
    } on MissingPluginException {
      return UsbBitPerfectStatus.unsupported;
    } on FormatException {
      return UsbBitPerfectStatus.unsupported;
    } on TypeError {
      return UsbBitPerfectStatus.unsupported;
    }
  }

  static void setUsbBitPerfectChangedListener(
    void Function(UsbBitPerfectStatus status)? listener,
  ) {
    if (listener == null) {
      _channel.setMethodCallHandler(null);
      return;
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'usbBitPerfectChanged') return;
      final raw = call.arguments;
      if (raw is! Map<Object?, Object?> || raw['apiSupported'] is! bool) {
        return;
      }
      listener(UsbBitPerfectStatus.fromMap(raw));
    });
  }
}
