import 'dart:typed_data';

import 'package:flutter/services.dart';

/// Phone me jitni SIM active hain unke subscription ids (dual SIM me 2).
/// READ_PHONE_STATE permission na ho ya kuch bhi galat ho to khali list aati hai.
class SimSubs {
  static const MethodChannel _channel = MethodChannel('sim_subs');

  static Future<List<int>> activeSubscriptionIds() async {
    try {
      final r = await _channel.invokeMethod<List<dynamic>>('getSubscriptionIds');
      return (r ?? const <dynamic>[]).map((e) => (e as num).toInt()).toList();
    } catch (_) {
      return <int>[];
    }
  }

  // ---- Shorts SleepGuard ----

  /// Service ka live status: enabled, running, pkg, shortScreen, progressReadable,
  /// wraps, seconds, fallbackSec. Galti par null.
  static Future<Map<String, dynamic>?> sleepGuardStatus() async {
    try {
      final r = await _channel.invokeMapMethod<String, dynamic>('sleepGuardStatus');
      return r;
    } catch (_) {
      return null;
    }
  }

  static Future<void> setSleepGuardFallback(int seconds) async {
    try {
      await _channel.invokeMethod<void>('setSleepGuardFallback', {'seconds': seconds});
    } catch (_) {}
  }

  static Future<void> openAccessibilitySettings() async {
    try {
      await _channel.invokeMethod<void>('openAccessibilitySettings');
    } catch (_) {}
  }

  static Future<void> requestBatteryUnrestricted() async {
    try {
      await _channel.invokeMethod<void>('requestBatteryUnrestricted');
    } catch (_) {}
  }

  // ---- WhatsApp Status Saver (errors PlatformException ke roop me aati hain) ----

  /// Folder chunne ki screen kholta hai. Chuna hua tree-uri deta hai, cancel par null.
  static Future<String?> statusPickFolder({bool business = false}) =>
      _channel.invokeMethod<String>('statusPickFolder', {'business': business});

  /// Photos/videos ki list: uri, name, mime, video, size, modified.
  static Future<List<Map<String, dynamic>>> statusList(String treeUri) async {
    final r = await _channel.invokeListMethod<Map<dynamic, dynamic>>('statusList', {'uri': treeUri});
    return (r ?? const <Map<dynamic, dynamic>>[])
        .map((m) => m.map((k, v) => MapEntry(k as String, v)))
        .toList();
  }

  static Future<Uint8List?> statusThumb(String docUri) =>
      _channel.invokeMethod<Uint8List>('statusThumb', {'uri': docUri});

  /// File ko app cache me copy karke path deta hai.
  static Future<String?> statusCopy(String docUri, String name) =>
      _channel.invokeMethod<String>('statusCopy', {'uri': docUri, 'name': name});

  static Future<bool> statusOpen(String docUri, String mime) async =>
      (await _channel.invokeMethod<bool>('statusOpen', {'uri': docUri, 'mime': mime})) ?? false;
}
