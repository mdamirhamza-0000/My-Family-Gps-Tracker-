// WhatsApp Status Saver: dekhe hue status (photo/video) gallery me save karo.
// WhatsApp dekhe hue status phone ke ".Statuses" folder me rakhta hai; user ek baar
// us folder ki permission deta hai (Android ka folder-picker) aur hum use padhte hain.
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sim_subs/sim_subs.dart';

class StatusSaverScreen extends StatefulWidget {
  const StatusSaverScreen({super.key});
  @override
  State<StatusSaverScreen> createState() => _StatusSaverScreenState();
}

class _StatusSaverScreenState extends State<StatusSaverScreen> {
  bool _business = false;
  String? _tree;
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _items = [];
  final Set<String> _selected = {};
  final Set<String> _saved = {};
  final Map<String, Future<Uint8List?>> _thumbs = {};
  bool _saving = false;

  String get _prefKey => _business ? 'status_tree_biz' : 'status_tree_wa';

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final p = await SharedPreferences.getInstance();
    _business = p.getBool('status_business') ?? false;
    _tree = p.getString(_prefKey);
    if (_tree == null) {
      if (mounted) setState(() => _loading = false);
    } else {
      await _load();
    }
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> _setBusiness(bool b) async {
    if (b == _business) return;
    final p = await SharedPreferences.getInstance();
    await p.setBool('status_business', b);
    setState(() {
      _business = b;
      _tree = p.getString(_prefKey);
      _items = [];
      _selected.clear();
      _error = null;
    });
    if (_tree != null) await _load();
  }

  Future<void> _pick() async {
    try {
      final t = await SimSubs.statusPickFolder(business: _business);
      if (t == null) return;
      final p = await SharedPreferences.getInstance();
      await p.setString(_prefKey, t);
      setState(() => _tree = t);
      await _load();
    } on PlatformException catch (e) {
      _snack(e.message ?? 'Folder nahi chuna ja saka.');
    }
  }

  Future<void> _load() async {
    final tree = _tree;
    if (tree == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await SimSubs.statusList(tree);
      if (!mounted) return;
      setState(() {
        _items = list;
        _thumbs.clear();
        _selected.removeWhere((u) => !list.any((m) => m['uri'] == u));
      });
    } on PlatformException catch (e) {
      if (!mounted) return;
      setState(() {
        _items = [];
        _error = switch (e.code) {
          'no_access' => 'Folder ki permission khatam ho gayi. Dobara folder chuno.',
          'no_statuses' =>
            'Chune hue folder me ".Statuses" nahi mila. Pehle WhatsApp me status dekho, phir sahi folder chuno.',
          _ => 'Status nahi padh paye: ${e.message}',
        };
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<bool> _saveOne(Map<String, dynamic> m) async {
    final uri = m['uri'] as String;
    final name = m['name'] as String;
    final path = await SimSubs.statusCopy(uri, name);
    if (path == null) return false;
    if (m['video'] == true) {
      await Gal.putVideo(path, album: 'WhatsApp Status');
    } else {
      await Gal.putImage(path, album: 'WhatsApp Status');
    }
    _saved.add(uri);
    return true;
  }

  Future<void> _save(List<Map<String, dynamic>> items) async {
    if (items.isEmpty || _saving) return;
    setState(() => _saving = true);
    var ok = 0;
    String? err;
    for (final m in items) {
      try {
        if (await _saveOne(m)) ok++;
      } on PlatformException catch (e) {
        err = e.message;
      } on GalException catch (e) {
        err = e.type.message;
      }
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _selected.clear();
    });
    _snack(ok > 0
        ? '$ok save ho gaye (gallery ke "WhatsApp Status" album me).'
        : 'Save nahi ho paya${err == null ? '' : ': $err'}');
  }

  Widget _grid(List<Map<String, dynamic>> items) {
    if (items.isEmpty) {
      return const Center(child: Text('Yahan koi status nahi.'));
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: GridView.builder(
        padding: const EdgeInsets.all(6),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3, mainAxisSpacing: 6, crossAxisSpacing: 6),
        itemCount: items.length,
        itemBuilder: (_, i) {
          final m = items[i];
          final uri = m['uri'] as String;
          final sel = _selected.contains(uri);
          final thumb = _thumbs.putIfAbsent(uri, () => SimSubs.statusThumb(uri));
          return GestureDetector(
            onTap: () {
              if (_selected.isNotEmpty) {
                setState(() => sel ? _selected.remove(uri) : _selected.add(uri));
              } else {
                SimSubs.statusOpen(uri, m['mime'] as String);
              }
            },
            onLongPress: () => setState(() => sel ? _selected.remove(uri) : _selected.add(uri)),
            child: Stack(fit: StackFit.expand, children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: FutureBuilder<Uint8List?>(
                  future: thumb,
                  builder: (_, s) => s.data == null
                      ? Container(
                          color: Colors.black12,
                          child: Icon(m['video'] == true ? Icons.videocam : Icons.image))
                      : Image.memory(s.data!, fit: BoxFit.cover, gaplessPlayback: true),
                ),
              ),
              if (m['video'] == true)
                const Positioned(
                    left: 4, bottom: 4, child: Icon(Icons.play_circle_fill, color: Colors.white, size: 22)),
              if (sel)
                Container(
                  decoration: BoxDecoration(
                    color: Colors.black38,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.green, width: 3),
                  ),
                  child: const Center(child: Icon(Icons.check_circle, color: Colors.green, size: 36)),
                ),
              Positioned(
                right: 2,
                bottom: 2,
                child: _saved.contains(uri)
                    ? const Padding(
                        padding: EdgeInsets.all(4),
                        child: Icon(Icons.download_done, color: Colors.greenAccent))
                    : IconButton(
                        visualDensity: VisualDensity.compact,
                        style: IconButton.styleFrom(backgroundColor: Colors.black45),
                        icon: const Icon(Icons.download, color: Colors.white, size: 20),
                        onPressed: _saving ? null : () => _save([m]),
                      ),
              ),
            ]),
          );
        },
      ),
    );
  }

  Widget _setup() => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.folder_open, size: 56),
            const SizedBox(height: 12),
            Text(
              _error ??
                  'Pehle WhatsApp me status dekho. Phir niche dabao aur khule folder me '
                      '"Is folder ka use karo" / "Use this folder" dabao.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _pick,
              icon: const Icon(Icons.folder),
              label: Text(_tree == null ? 'Status folder chuno' : 'Folder dobara chuno'),
            ),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final images = _items.where((m) => m['video'] != true).toList();
    final videos = _items.where((m) => m['video'] == true).toList();
    final ready = _tree != null && _error == null;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(_selected.isEmpty ? 'WhatsApp Status' : '${_selected.length} chune'),
          actions: [
            if (_selected.isNotEmpty)
              IconButton(
                tooltip: 'Chune hue save karo',
                icon: const Icon(Icons.download),
                onPressed: _saving
                    ? null
                    : () => _save(_items.where((m) => _selected.contains(m['uri'])).toList()),
              ),
            if (_tree != null)
              IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh), onPressed: _load),
            if (_tree != null)
              IconButton(tooltip: 'Folder badlo', icon: const Icon(Icons.folder), onPressed: _pick),
          ],
          bottom: ready
              ? TabBar(tabs: [Tab(text: 'Photos (${images.length})'), Tab(text: 'Videos (${videos.length})')])
              : null,
        ),
        body: Column(children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('WhatsApp')),
                ButtonSegment(value: true, label: Text('WA Business')),
              ],
              selected: {_business},
              onSelectionChanged: (s) => _setBusiness(s.first),
            ),
          ),
          if (_saving) const LinearProgressIndicator(),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : !ready
                    ? _setup()
                    : TabBarView(children: [_grid(images), _grid(videos)]),
          ),
        ]),
      ),
    );
  }
}
