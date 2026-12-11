// EREST: link se video download + apni video par awaaz/effects.
// Heavy kaam apne chhote server (erest_server) par hota hai.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'erest_api.dart';

const _kUrlPref = 'erest_server_url';
const _kKeyPref = 'erest_api_key';

const _effectLabels = <String, String>{
  'shake': 'Shake (hilna)',
  'zoom_pulse': 'Zoom pulse',
  'color_pop': 'Color pop',
  'vignette': 'Vignette',
  'flash': 'Flash',
  'fade': 'Fade in/out',
};

class ErestScreen extends StatefulWidget {
  const ErestScreen({super.key});
  @override
  State<ErestScreen> createState() => _ErestScreenState();
}

class _ErestScreenState extends State<ErestScreen> {
  final _link = TextEditingController();
  String _server = '';
  String _key = '';
  bool _loaded = false;

  // Section 1
  bool _dlBusy = false;
  String _dlStatus = '';
  double? _dlProgress;
  String? _lastJobId; // abhi download hui video ka server job
  String? _lastName;

  // Section 2
  bool _useLast = true;
  File? _soundFile;
  File? _ownFile;
  final Set<String> _effects = {'zoom_pulse', 'fade'};
  bool _keepOrig = false;
  double _origVol = 0.3;
  bool _rmBusy = false;
  String _rmStatus = '';
  double? _rmProgress;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _loadPrefs() async {
    final p = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _server = p.getString(_kUrlPref) ?? '';
      _key = p.getString(_kKeyPref) ?? '';
      _loaded = true;
    });
    if (_server.isEmpty || _key.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _settings());
    }
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  ErestApi? _api() {
    final base = ErestApi.normalizeBase(_server);
    if (base.isEmpty || _key.trim().isEmpty) {
      _snack('Pehle server ki settings bharo (upar gear icon).');
      _settings();
      return null;
    }
    return ErestApi(base, _key.trim());
  }

  Future<void> _settings() async {
    final u = TextEditingController(text: _server);
    final k = TextEditingController(text: _key);
    String test = '';
    bool testing = false;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('EREST server'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                controller: u,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Server URL',
                  hintText: 'my-erest.onrender.com',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: k,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'API key'),
              ),
              const SizedBox(height: 12),
              if (testing) const LinearProgressIndicator(),
              if (test.isNotEmpty) Text(test),
            ]),
          ),
          actions: [
            TextButton(
              onPressed: testing
                  ? null
                  : () async {
                      setD(() {
                        testing = true;
                        test = 'Server jaag raha hai... (1 min lag sakta hai)';
                      });
                      String r;
                      try {
                        r = await ErestApi(ErestApi.normalizeBase(u.text), k.text.trim()).health();
                      } on ErestException catch (e) {
                        r = e.message;
                      }
                      setD(() {
                        testing = false;
                        test = r;
                      });
                    },
              child: const Text('Test'),
            ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                final p = await SharedPreferences.getInstance();
                await p.setString(_kUrlPref, u.text.trim());
                await p.setString(_kKeyPref, k.text.trim());
                if (!mounted) return;
                setState(() {
                  _server = u.text.trim();
                  _key = k.text.trim();
                });
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    u.dispose();
    k.dispose();
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    final t = d?.text?.trim();
    if (t != null && t.isNotEmpty) setState(() => _link.text = t);
  }

  Future<void> _saveToGallery(File f) async {
    try {
      await Gal.putVideo(f.path, album: 'EREST');
    } on GalException catch (e) {
      throw ErestException('Gallery me save nahi hui: ${e.type.message}');
    }
  }

  Future<void> _download() async {
    final url = _link.text.trim();
    if (url.isEmpty) {
      _snack('Pehle video ka link paste karo.');
      return;
    }
    final api = _api();
    if (api == null) return;
    setState(() {
      _dlBusy = true;
      _dlStatus = 'Server ko bhej rahe hain...';
      _dlProgress = null;
    });
    try {
      final id = await api.startDownload(url);
      final job = await api.waitFor(id, (j) {
        if (!mounted) return;
        setState(() {
          _dlStatus = j.message.isEmpty ? 'Download ho raha hai...' : j.message;
          _dlProgress = j.progress;
        });
      });
      setState(() {
        _dlStatus = 'Phone me utaar rahe hain...';
        _dlProgress = null;
      });
      final file = await api.fetchFile(id,
          name: job.filename, onProgress: (p) => mounted ? setState(() => _dlProgress = p) : null);
      await _saveToGallery(file);
      if (!mounted) return;
      setState(() {
        _lastJobId = id;
        _lastName = job.filename ?? 'video.mp4';
        _useLast = true;
        _dlStatus = 'Ho gaya! Gallery ke "EREST" album me save hai.';
      });
    } on ErestException catch (e) {
      if (mounted) setState(() => _dlStatus = e.message);
    } finally {
      if (mounted) {
        setState(() {
          _dlBusy = false;
          _dlProgress = null;
        });
      }
    }
  }

  Future<File?> _pickVideo() async {
    final x = await ImagePicker().pickVideo(source: ImageSource.gallery);
    return x == null ? null : File(x.path);
  }

  Future<void> _remix() async {
    final useLast = _useLast && _lastJobId != null;
    if (!useLast && _soundFile == null) {
      _snack('Jis video ki awaaz leni hai wo chuno ya pehle download karo.');
      return;
    }
    if (_ownFile == null) {
      _snack('Apni video chuno.');
      return;
    }
    final api = _api();
    if (api == null) return;
    setState(() {
      _rmBusy = true;
      _rmStatus = 'Video upload ho rahi hai...';
      _rmProgress = null;
    });
    try {
      final id = await api.startRemix(
        ownVideo: _ownFile!,
        soundVideo: useLast ? null : _soundFile,
        soundJob: useLast ? _lastJobId : null,
        effects: _effects.toList(),
        keepOriginalAudio: _keepOrig,
        originalVolume: _origVol,
      );
      final job = await api.waitFor(id, (j) {
        if (!mounted) return;
        setState(() {
          _rmStatus = j.message.isEmpty ? 'Video ban rahi hai...' : j.message;
          _rmProgress = j.progress;
        });
      });
      setState(() {
        _rmStatus = 'Phone me utaar rahe hain...';
        _rmProgress = null;
      });
      final file = await api.fetchFile(id,
          name: job.filename, onProgress: (p) => mounted ? setState(() => _rmProgress = p) : null);
      await _saveToGallery(file);
      if (mounted) setState(() => _rmStatus = 'Ho gaya! Nayi video gallery ke "EREST" album me hai.');
    } on ErestException catch (e) {
      if (mounted) setState(() => _rmStatus = e.message);
    } finally {
      if (mounted) {
        setState(() {
          _rmBusy = false;
          _rmProgress = null;
        });
      }
    }
  }

  Widget _status(String text, double? progress, bool busy) {
    if (text.isEmpty && !busy) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (busy) LinearProgressIndicator(value: progress),
        if (text.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(text)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasLast = _lastJobId != null;
    final useLast = _useLast && hasLast;
    return Scaffold(
      appBar: AppBar(
        title: const Text('EREST'),
        actions: [
          IconButton(
            tooltip: 'Server settings',
            icon: const Icon(Icons.settings),
            onPressed: _settings,
          ),
        ],
      ),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                // ---- 1: Download ----
                Text('1. Video download', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                TextField(
                  controller: _link,
                  keyboardType: TextInputType.url,
                  enabled: !_dlBusy,
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    labelText: 'Instagram / Facebook / Snapchat / YouTube link',
                    suffixIcon: IconButton(
                      tooltip: 'Paste',
                      icon: const Icon(Icons.content_paste),
                      onPressed: _dlBusy ? null : _paste,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _dlBusy ? null : _download,
                  icon: const Icon(Icons.download),
                  label: const Text('Download karo'),
                ),
                _status(_dlStatus, _dlProgress, _dlBusy),
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    'Sirf apni ya jiski ijazat ho wahi video download karo. Platform ke rules aur copyright ka dhyan rakho.',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ),
                const Divider(height: 40),

                // ---- 2: Effects + sound ----
                Text('2. Animation effect & sound effect with own video',
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 4),
                const Text('Download wali video ki awaaz + ready effects apni video par lagao.'),
                const SizedBox(height: 12),
                const Text('Awaaz kahan se?', style: TextStyle(fontWeight: FontWeight.w600)),
                if (hasLast)
                  RadioListTile<bool>(
                    contentPadding: EdgeInsets.zero,
                    value: true,
                    groupValue: _useLast,
                    onChanged: _rmBusy ? null : (v) => setState(() => _useLast = true),
                    title: const Text('Abhi download hui video'),
                    subtitle: Text(_lastName ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                RadioListTile<bool>(
                  contentPadding: EdgeInsets.zero,
                  value: false,
                  groupValue: hasLast ? _useLast : false,
                  onChanged: _rmBusy ? null : (v) => setState(() => _useLast = false),
                  title: const Text('Gallery se video'),
                  subtitle: Text(_soundFile == null ? 'Chuni nahi' : _soundFile!.path.split('/').last,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                if (!useLast)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: _rmBusy
                          ? null
                          : () async {
                              final f = await _pickVideo();
                              if (f != null && mounted) setState(() => _soundFile = f);
                            },
                      icon: const Icon(Icons.audiotrack),
                      label: const Text('Awaaz wali video chuno'),
                    ),
                  ),
                const SizedBox(height: 12),
                const Text('Meri video', style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Row(children: [
                  OutlinedButton.icon(
                    onPressed: _rmBusy
                        ? null
                        : () async {
                            final f = await _pickVideo();
                            if (f != null && mounted) setState(() => _ownFile = f);
                          },
                    icon: const Icon(Icons.video_file),
                    label: const Text('Apni video chuno'),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(_ownFile == null ? '' : _ownFile!.path.split('/').last,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ]),
                const SizedBox(height: 12),
                const Text('Effects', style: TextStyle(fontWeight: FontWeight.w600)),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final e in _effectLabels.entries)
                      FilterChip(
                        label: Text(e.value),
                        selected: _effects.contains(e.key),
                        onSelected: _rmBusy
                            ? null
                            : (v) => setState(() => v ? _effects.add(e.key) : _effects.remove(e.key)),
                      ),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Meri video ki asli awaaz bhi rakho'),
                  value: _keepOrig,
                  onChanged: _rmBusy ? null : (v) => setState(() => _keepOrig = v),
                ),
                if (_keepOrig)
                  Row(children: [
                    const Text('Volume'),
                    Expanded(
                      child: Slider(
                        value: _origVol,
                        min: 0.05,
                        max: 1,
                        onChanged: _rmBusy ? null : (v) => setState(() => _origVol = v),
                      ),
                    ),
                    Text('${(_origVol * 100).round()}%'),
                  ]),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _rmBusy ? null : _remix,
                  icon: const Icon(Icons.movie_edit),
                  label: const Text('Video banao'),
                ),
                _status(_rmStatus, _rmProgress, _rmBusy),
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    'Note: original video ke asli editing effects copy nahi hote. Yahan ready effects lagte hain.',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ),
              ],
            ),
    );
  }
}
