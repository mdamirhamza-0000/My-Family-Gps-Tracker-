// EREST server ka client (erest_server/app.py). Lambe kaam "jobs" hain:
// job banao -> status poll karo -> taiyaar hone par file download karo.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

class ErestException implements Exception {
  final String message;
  ErestException(this.message);
  @override
  String toString() => message;
}

class ErestJob {
  final String id;
  final String status; // running | done | error
  final double? progress; // 0..1, null = pata nahi
  final String message;
  final String? error;
  final String? filename;
  const ErestJob({
    required this.id,
    required this.status,
    required this.progress,
    required this.message,
    this.error,
    this.filename,
  });

  factory ErestJob.fromJson(Map<String, dynamic> j) => ErestJob(
        id: (j['id'] as String?) ?? '',
        status: (j['status'] as String?) ?? 'running',
        progress: (j['progress'] as num?)?.toDouble(),
        message: (j['message'] as String?) ?? '',
        error: j['error'] as String?,
        filename: j['filename'] as String?,
      );
}

class ErestApi {
  final String baseUrl;
  final String apiKey;
  ErestApi(this.baseUrl, this.apiKey);

  /// "my-server.onrender.com/" -> "https://my-server.onrender.com"
  static String normalizeBase(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return '';
    if (!s.startsWith('http://') && !s.startsWith('https://')) s = 'https://$s';
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }

  Map<String, String> get _headers => {'X-API-Key': apiKey};
  Uri _u(String path) => Uri.parse('$baseUrl$path');

  // Free hosting ka server soya ho to pehli request ~1 minute le sakti hai.
  static const _wake = Duration(seconds: 90);

  Future<T> _guard<T>(Future<T> Function() f) async {
    try {
      return await f();
    } on ErestException {
      rethrow;
    } on TimeoutException {
      throw ErestException(
          'Server ne jawab nahi diya. Free server soya ho sakta hai: 1 minute baad dobara try karo.');
    } on SocketException {
      throw ErestException('Server se connect nahi ho paya. Internet aur Server URL check karo.');
    } on HandshakeException {
      throw ErestException('Server se secure connection nahi ban paya. URL https:// se shuru hona chahiye.');
    } on http.ClientException {
      throw ErestException('Server se connect nahi ho paya. Internet aur Server URL check karo.');
    } on FormatException {
      throw ErestException('Server URL galat lag raha hai.');
    }
  }

  dynamic _body(http.Response r) {
    dynamic body;
    try {
      body = jsonDecode(utf8.decode(r.bodyBytes));
    } catch (_) {}
    if (r.statusCode >= 200 && r.statusCode < 300) return body;
    if (r.statusCode == 401) {
      throw ErestException('API key galat hai. Settings me check karo.');
    }
    final detail = (body is Map && body['detail'] is String) ? body['detail'] as String : null;
    throw ErestException(detail ?? 'Server error (${r.statusCode}). URL sahi hai?');
  }

  /// Server chal raha hai? yt-dlp ka version batata hai.
  Future<String> health() => _guard(() async {
        final r = await http.get(_u('/health')).timeout(_wake);
        final b = _body(r);
        if (b is! Map || b['ok'] != true) {
          throw ErestException('Ye EREST server nahi lag raha.');
        }
        // API key bhi jaanch lo (health bina key ke chalta hai).
        final k = await http.get(_u('/api/jobs/none'), headers: _headers).timeout(_wake);
        if (k.statusCode == 401) throw ErestException('Server mila, par API key galat hai.');
        final ff = b['ffmpeg'] == true ? 'ffmpeg OK' : 'ffmpeg NAHI';
        return 'Server OK • yt-dlp ${b['yt_dlp']} • $ff';
      });

  Future<String> startDownload(String url) => _guard(() async {
        final r = await http
            .post(_u('/api/download'),
                headers: {..._headers, 'Content-Type': 'application/json'},
                body: jsonEncode({'url': url}))
            .timeout(_wake);
        return (_body(r) as Map)['job_id'] as String;
      });

  Future<String> startRemix({
    required File ownVideo,
    File? soundVideo,
    String? soundJob,
    required List<String> effects,
    required bool keepOriginalAudio,
    required double originalVolume,
  }) =>
      _guard(() async {
        final req = http.MultipartRequest('POST', _u('/api/remix'))
          ..headers.addAll(_headers)
          ..fields['effects'] = effects.join(',')
          ..fields['keep_original_audio'] = keepOriginalAudio ? 'true' : 'false'
          ..fields['original_volume'] = originalVolume.toStringAsFixed(2);
        if (soundJob != null) req.fields['sound_job'] = soundJob;
        req.files.add(await http.MultipartFile.fromPath('own_video', ownVideo.path));
        if (soundVideo != null) {
          req.files.add(await http.MultipartFile.fromPath('sound_video', soundVideo.path));
        }
        final streamed = await req.send().timeout(const Duration(minutes: 15));
        final r = await http.Response.fromStream(streamed);
        return (_body(r) as Map)['job_id'] as String;
      });

  Future<ErestJob> job(String id) => _guard(() async {
        final r = await http.get(_u('/api/jobs/$id'), headers: _headers).timeout(_wake);
        return ErestJob.fromJson((_body(r) as Map).cast<String, dynamic>());
      });

  /// Job khatam hone tak har 2 second me poochta hai. Error par ErestException.
  Future<ErestJob> waitFor(String id, void Function(ErestJob) onUpdate,
      {Duration timeout = const Duration(minutes: 25)}) async {
    final end = DateTime.now().add(timeout);
    var failures = 0;
    while (DateTime.now().isBefore(end)) {
      try {
        final j = await job(id);
        failures = 0;
        onUpdate(j);
        if (j.status == 'done') return j;
        if (j.status == 'error') throw ErestException(j.error ?? 'Kaam fail ho gaya.');
      } on ErestException catch (e) {
        // Network atak jaye to thodi der aur koshish; server ka asli error turant dikhao.
        failures++;
        if (failures >= 5 || e.message.contains('Job nahi mila') || !e.message.contains('connect')) rethrow;
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    throw ErestException('Bahut der lag gayi. Baad me dobara try karo.');
  }

  /// Taiyaar file phone ki temp folder me download karta hai.
  Future<File> fetchFile(String id,
      {String? name, void Function(double?)? onProgress}) =>
      _guard(() async {
        final client = http.Client();
        try {
          final req = http.Request('GET', _u('/api/jobs/$id/file'))..headers.addAll(_headers);
          final resp = await client.send(req).timeout(_wake);
          if (resp.statusCode != 200) {
            _body(await http.Response.fromStream(resp)); // error ban kar uthega
            throw ErestException('File download nahi hui (${resp.statusCode}).');
          }
          final dir = await getTemporaryDirectory();
          final safe = (name ?? 'video.mp4').replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
          final file = File('${dir.path}/${DateTime.now().millisecondsSinceEpoch}_$safe');
          final total = resp.contentLength ?? 0;
          var got = 0;
          final sink = file.openWrite();
          try {
            await for (final c in resp.stream) {
              sink.add(c);
              got += c.length;
              if (total > 0) onProgress?.call(got / total);
            }
          } finally {
            await sink.close();
          }
          return file;
        } finally {
          client.close();
        }
      });
}
