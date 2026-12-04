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
}
