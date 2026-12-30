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

  static final _ansiEscapePattern = RegExp(r'\x1B\[[0-?]*[ -/]*[@-~]');
  static final _controlCharPattern = RegExp(r'[\x00-\x1F\x7F]+');
  static final _whitespaceRunPattern = RegExp(r'\s+');

  static String? _sanitizeName(String raw) {
    final cleaned = raw
        .replaceAll(_ansiEscapePattern, '')
        .replaceAll(_controlCharPattern, ' ')
        .replaceAll(_whitespaceRunPattern, ' ')
        .trim();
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
}
