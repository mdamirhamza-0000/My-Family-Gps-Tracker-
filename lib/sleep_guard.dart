import 'dart:async';

import 'package:flutter/material.dart';
import 'package:sim_subs/sim_subs.dart';

/// Hamburger menu wali "Shorts SleepGuard" screen.
/// YouTube / Instagram / Facebook / Snapchat me same short video 5 baar loop ho
/// (ya set kiye seconds tak same video chalta rahe) to phone ki screen lock ho jaati hai.
class SleepGuardScreen extends StatefulWidget {
  const SleepGuardScreen({super.key});

  @override
  State<SleepGuardScreen> createState() => _SleepGuardScreenState();
}

class _SleepGuardScreenState extends State<SleepGuardScreen>
    with WidgetsBindingObserver {
  Timer? _timer;
  Map<String, dynamic>? _s;
  double? _dragSeconds; // slider ko drag karte waqt local value

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final s = await SimSubs.sleepGuardStatus();
    if (!mounted) return;
    setState(() => _s = s);
  }

  bool _b(String k) => _s?[k] == true;
  int _i(String k) => (_s?[k] as num?)?.toInt() ?? 0;

  Widget _row(String label, bool ok, {String? value}) => ListTile(
        dense: true,
        leading: Icon(ok ? Icons.check_circle : Icons.cancel,
            color: ok ? Colors.green : Colors.redAccent),
        title: Text(label),
        trailing: value == null ? null : Text(value),
      );

  @override
  Widget build(BuildContext context) {
    final enabled = _b('enabled');
    final seconds = _dragSeconds ?? _i('fallbackSec').toDouble();
    final sliderValue = seconds.clamp(30, 320).toDouble();

    return Scaffold(
      appBar: AppBar(title: const Text('Shorts SleepGuard')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Neend me Shorts/Reels ka loop band karo. Same video 5 baar repeat ho '
            'to phone ki screen apne aap lock ho jaati hai.\n'
            'YouTube, Instagram, Facebook aur Snapchat par kaam karta hai. '
            'Sirf screen ka text (hash banakar, kuch save nahi hota) aur video ka '
            'progress bar padha jaata hai; kuch bhi bahar nahi bheja jaata.',
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: SimSubs.openAccessibilitySettings,
            icon: const Icon(Icons.accessibility_new),
            label: Text(enabled
                ? 'Accessibility settings kholo'
                : 'Chalu karo (Accessibility me ON karo)'),
          ),
          if (!enabled)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'Settings → Accessibility → Installed apps / Downloaded apps me '
                '"Shorts SleepGuard" chuno aur ON karo. Android "restricted setting" '
                'dikhaye to App info → ⋮ → "Allow restricted settings" dabao.',
                style: TextStyle(fontSize: 12),
              ),
            ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: SimSubs.requestBatteryUnrestricted,
            icon: const Icon(Icons.battery_charging_full),
            label: const Text('Battery: Unrestricted karo'),
          ),
          const Divider(height: 32),
          Text(
            'Time fallback: ${seconds.round()} second',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const Text(
            'Agar loop gin na paaye (app progress bar nahi dikhata), to same video '
            'itne second screen par rahe to bhi screen lock ho jaayegi.',
            style: TextStyle(fontSize: 12),
          ),
          Slider(
            min: 30,
            max: 320,
            divisions: 29,
            value: sliderValue,
            label: '${sliderValue.round()} s',
            onChanged: (v) => setState(() => _dragSeconds = v),
            onChangeEnd: (v) async {
              await SimSubs.setSleepGuardFallback(v.round());
              if (mounted) setState(() => _dragSeconds = null);
              _refresh();
            },
          ),
          const Divider(height: 32),
          Text('Live status', style: Theme.of(context).textTheme.titleMedium),
          _row('Service ON hai', enabled),
          _row('Service chal rahi hai', _b('running')),
          _row('Short screen mili', _b('shortScreen'),
              value: (_s?['pkg'] as String?)?.split('.').last),
          _row('Progress bar padha ja raha hai', _b('progressReadable')),
          ListTile(
            dense: true,
            leading: const Icon(Icons.loop),
            title: const Text('Loop gine gaye'),
            trailing: Text('${_i('wraps')} / 4'),
          ),
          ListTile(
            dense: true,
            leading: const Icon(Icons.timer),
            title: const Text('Same video par seconds'),
            trailing: Text('${_i('seconds')}'),
          ),
        ],
      ),
    );
  }
}
