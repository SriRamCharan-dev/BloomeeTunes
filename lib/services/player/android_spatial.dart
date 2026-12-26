import 'package:flutter/services.dart';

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
}
