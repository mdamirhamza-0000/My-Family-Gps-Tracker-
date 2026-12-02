// In-app updater: GitHub Releases se naya APK check karta hai, download karta hai
// aur Android ke installer se install karwata hai (purani app ke upar update).
//
// CI (.github/workflows/build-apk.yml) har build par tag `v1.0.<run_number>` ke saath
// release banata hai, aur app ko --dart-define=APP_BUILD=<run_number> deta hai.
// Isliye "naya version" = release ke tag ka aakhri number > app ka APP_BUILD.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart' hide ServiceStatus;

/// GitHub repo jahan se updates aate hain ("owner/repo").
const String kUpdateRepo = 'mdamirhamza-0000/My-Family-Gps-Tracker-';

/// CI isse set karta hai. Local/debug build me 0 (tab auto-check band rehta hai).
const int kBuildNumber = int.fromEnvironment('APP_BUILD', defaultValue: 0);
const String kVersionName = String.fromEnvironment('APP_VERSION', defaultValue: 'dev');

class UpdateInfo {
  final String tag;
  final int build;
  final String apkUrl;
  final int size;
  final String notes;
  const UpdateInfo({
    required this.tag,
    required this.build,
    required this.apkUrl,
    required this.size,
    required this.notes,
  });
}

/// Latest release laata hai. Release/APK na mile to null; network error par exception.
Future<UpdateInfo?> fetchLatestRelease() async {
  final res = await http.get(
    Uri.parse('https://api.github.com/repos/$kUpdateRepo/releases/latest'),
    headers: const {
      'Accept': 'application/vnd.github+json',
      'X-GitHub-Api-Version': '2022-11-28',
    },
  ).timeout(const Duration(seconds: 20));
  if (res.statusCode == 404) return null; // abhi koi release nahi
  if (res.statusCode != 200) {
    throw HttpException('GitHub ne ${res.statusCode} diya');
  }
  final j = jsonDecode(res.body) as Map<String, dynamic>;
  final tag = (j['tag_name'] as String?) ?? '';
  final m = RegExp(r'(\d+)\s*$').firstMatch(tag);
  final build = m == null ? null : int.tryParse(m.group(1)!);
  if (build == null) return null;
  for (final a in (j['assets'] as List? ?? const [])) {
    final name = ((a as Map)['name'] as String?) ?? '';
    final url = a['browser_download_url'] as String?;
    if (name.toLowerCase().endsWith('.apk') && url != null) {
      return UpdateInfo(
        tag: tag,
        build: build,
        apkUrl: url,
        size: (a['size'] as num?)?.toInt() ?? 0,
        notes: ((j['body'] as String?) ?? '').trim(),
      );
    }
  }
  return null;
}

/// Update check + dialog. [silent] = true: sirf tab kuch dikhao jab naya version ho
/// (app khulte waqt). false: "latest hai" ya error bhi batao (menu se manual check).
Future<void> checkForUpdateUi(BuildContext context, {bool silent = false}) async {
  if (!Platform.isAndroid) return;
  if (silent && kBuildNumber == 0) return; // dev build
  final messenger = ScaffoldMessenger.of(context);
  UpdateInfo? info;
  try {
    info = await fetchLatestRelease();
  } catch (_) {
    if (!silent) {
      messenger.showSnackBar(const SnackBar(
          content: Text('Update check nahi ho paya. Internet check karo.')));
    }
    return;
  }
  if (!context.mounted) return;
  if (info == null || info.build <= kBuildNumber) {
    if (!silent) {
      messenger.showSnackBar(SnackBar(
          content: Text('Aap latest version par ho ($kVersionName).')));
    }
    return;
  }
  final update = info; // non-null (upar check ho chuka)
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Naya version available'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Aapka version: $kVersionName\nNaya version: ${update.tag}'
                '${update.size > 0 ? '\nSize: ${(update.size / 1048576).toStringAsFixed(1)} MB' : ''}'),
            if (update.notes.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(update.notes),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false), child: const Text('Baad me')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, true), child: const Text('Update karo')),
      ],
    ),
  );
  if (go != true || !context.mounted) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _DownloadDialog(info: update),
  );
}

class _DownloadDialog extends StatefulWidget {
  final UpdateInfo info;
  const _DownloadDialog({required this.info});

  @override
  State<_DownloadDialog> createState() => _DownloadDialogState();
}

class _DownloadDialogState extends State<_DownloadDialog> {
  double? _progress; // 0..1, null = pata nahi
  String? _error;
  bool _installing = false;
  bool _cancelled = false;
  http.Client? _client;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    final client = http.Client();
    _client = client;
    try {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/family-gps-update.apk');
      if (await file.exists()) await file.delete();

      final resp = await client.send(http.Request('GET', Uri.parse(widget.info.apkUrl)));
      if (resp.statusCode != 200) {
        throw HttpException('Download fail (${resp.statusCode})');
      }
      final total = (resp.contentLength != null && resp.contentLength! > 0)
          ? resp.contentLength!
          : widget.info.size;
      final sink = file.openWrite();
      var got = 0;
      var shown = -1;
      try {
        await for (final chunk in resp.stream) {
          sink.add(chunk);
          got += chunk.length;
          if (total > 0) {
            final pct = (got * 100 ~/ total).clamp(0, 100);
            if (pct != shown && mounted) {
              shown = pct;
              setState(() => _progress = pct / 100);
            }
          }
        }
      } finally {
        await sink.close();
      }
      if (widget.info.size > 0 && got != widget.info.size) {
        throw const HttpException('Download adhura reh gaya');
      }

      if (mounted) setState(() => _installing = true);
      // Android 8+: "Unknown apps install karne do" permission (ek baar).
      var st = await Permission.requestInstallPackages.status;
      if (!st.isGranted) st = await Permission.requestInstallPackages.request();
      if (!st.isGranted) {
        throw const HttpException(
            'Install ki permission nahi mili. Settings me "Is app ko install karne do" ON karo.');
      }
      final r = await OpenFilex.open(file.path,
          type: 'application/vnd.android.package-archive');
      if (r.type != ResultType.done) {
        throw HttpException('Installer nahi khula: ${r.message}');
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      if (_cancelled) {
        Navigator.pop(context);
        return;
      }
      setState(() {
        _installing = false;
        _error = e is HttpException ? e.message : 'Download nahi ho paya. Internet check karo.';
      });
    } finally {
      client.close();
    }
  }

  @override
  void dispose() {
    _client?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final failed = _error != null;
    return AlertDialog(
      title: Text(failed ? 'Update fail' : 'Update ho raha hai'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (failed)
            Text(_error!)
          else ...[
            Text(_installing
                ? 'Installer khul raha hai… "Install" / "Update" dabao.'
                : 'Download ho raha hai ${widget.info.tag}…'),
            const SizedBox(height: 16),
            LinearProgressIndicator(value: _installing ? null : _progress),
            if (!_installing && _progress != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('${(_progress! * 100).round()}%'),
              ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () {
            _cancelled = true;
            _client?.close();
            if (failed || _installing) Navigator.pop(context);
          },
          child: Text(failed ? 'Band karo' : 'Cancel'),
        ),
      ],
    );
  }
}
