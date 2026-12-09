// Location History & Movement Path (pichhle 24 ghante).
//
// Upar 60%: OpenStreetMap (flutter_map, koi API key nahi) par lal dots + neeli line.
// Neeche 40%: time-wise timeline list. List me kisi time par tap karo to map
// usi point par animate hokar zoom ho jata hai.
//
// Data: families/{code}/members/{memberId}/history/{epochMs}
//   latitude, longitude, accuracy, timestamp (server time), expireAt
// Doc id = phone ka asli time (ms). Offline rehne par bhi time sahi dikhe, isliye
// dikhane ke liye id se time lete hain (na mile to `timestamp` field).

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

class HistoryPoint {
  final LatLng pos;
  final DateTime time;
  final double? accuracy;
  const HistoryPoint(this.pos, this.time, this.accuracy);
}

class LocationHistoryPage extends StatefulWidget {
  final String title;
  final CollectionReference<Map<String, dynamic>> history;
  const LocationHistoryPage({super.key, required this.title, required this.history});

  @override
  State<LocationHistoryPage> createState() => _LocationHistoryPageState();
}

class _LocationHistoryPageState extends State<LocationHistoryPage>
    with SingleTickerProviderStateMixin {
  static const double _rowHeight = 64;

  final MapController _map = MapController();
  final ScrollController _scroll = ScrollController();
  late final AnimationController _anim =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 650));
  VoidCallback? _tick;

  List<HistoryPoint> _points = []; // purani -> nayi (line isi order me judti hai)
  bool _loading = true;
  bool _mapReady = false;
  String? _error;
  int? _selected; // _points ka index

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    if (_tick != null) _anim.removeListener(_tick!);
    _anim.dispose();
    _scroll.dispose();
    _map.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final since =
          Timestamp.fromDate(DateTime.now().subtract(const Duration(hours: 24)));
      // Ek hi field par filter + order => koi composite index nahi chahiye.
      final snap = await widget.history
          .where('timestamp', isGreaterThan: since)
          .orderBy('timestamp')
          .get()
          .timeout(const Duration(seconds: 20));
      final pts = <HistoryPoint>[];
      for (final d in snap.docs) {
        final m = d.data();
        final lat = (m['latitude'] as num?)?.toDouble();
        final lng = (m['longitude'] as num?)?.toDouble();
        if (lat == null || lng == null) continue;
        final ms = int.tryParse(d.id);
        final time = ms != null
            ? DateTime.fromMillisecondsSinceEpoch(ms)
            : (m['timestamp'] as Timestamp?)?.toDate();
        if (time == null) continue;
        pts.add(HistoryPoint(
            LatLng(lat, lng), time, (m['accuracy'] as num?)?.toDouble()));
      }
      pts.sort((a, b) => a.time.compareTo(b.time));
      if (!mounted) return;
      setState(() {
        _points = pts;
        _selected = null;
        _loading = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => _fitAll());
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'History nahi mil payi. Internet check karke dobara try karo.';
      });
    }
  }

  /// Saare points ek saath dikhao.
  void _fitAll() {
    if (!_mapReady || _points.isEmpty) return;
    if (_points.length == 1) {
      _map.move(_points.first.pos, 16);
      return;
    }
    _map.fitCamera(CameraFit.bounds(
      bounds: LatLngBounds.fromPoints(_points.map((p) => p.pos).toList()),
      padding: const EdgeInsets.all(48),
      maxZoom: 17,
    ));
  }

  /// Map ko smoothly (move + zoom) dest par le jao.
  void _animateTo(LatLng dest, double destZoom) {
    if (!_mapReady) return;
    final cam = _map.camera;
    final lat = Tween<double>(begin: cam.center.latitude, end: dest.latitude);
    final lng = Tween<double>(begin: cam.center.longitude, end: dest.longitude);
    final zoom = Tween<double>(begin: cam.zoom, end: destZoom);
    final curve = CurvedAnimation(parent: _anim, curve: Curves.easeInOut);
    if (_tick != null) _anim.removeListener(_tick!);
    _tick = () => _map.move(
          LatLng(lat.evaluate(curve), lng.evaluate(curve)),
          zoom.evaluate(curve),
        );
    _anim.addListener(_tick!);
    _anim.forward(from: 0);
  }

  void _select(int index, {bool scrollList = false}) {
    setState(() => _selected = index);
    _animateTo(_points[index].pos, 17);
    if (scrollList && _scroll.hasClients) {
      // List nayi-se-purani dikhti hai, isliye index ulta.
      final row = _points.length - 1 - index;
      final max = _scroll.position.maxScrollExtent;
      _scroll.animateTo((row * _rowHeight).clamp(0.0, max),
          duration: const Duration(milliseconds: 350), curve: Curves.easeOut);
    }
  }

  static String _fmt(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final ap = t.hour >= 12 ? 'PM' : 'AM';
    final now = DateTime.now();
    final today = t.year == now.year && t.month == now.month && t.day == now.day;
    return '${today ? '' : 'Kal '}${two(h)}:${two(t.minute)} $ap';
  }

  static String _acc(double? a) => (a == null || a < 0) ? '' : ' • ±${a.round()}m';

  Marker _marker(int i) {
    final sel = i == _selected;
    final size = sel ? 22.0 : 12.0;
    return Marker(
      point: _points[i].pos,
      width: 30,
      height: 30,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _select(i, scrollList: true),
        child: Center(
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: sel ? Colors.orange : Colors.red,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 2),
              boxShadow: const [BoxShadow(blurRadius: 2, color: Colors.black38)],
            ),
          ),
        ),
      ),
    );
  }

  Widget _mapView() {
    // Chuna hua point sabse upar dikhe, isliye aakhir me.
    final order = [
      for (var i = 0; i < _points.length; i++)
        if (i != _selected) i,
      if (_selected != null) _selected!,
    ];
    return Stack(
      children: [
        FlutterMap(
          mapController: _map,
          options: MapOptions(
            initialCenter: const LatLng(22.5, 80.0), // India; points aate hi fit hota hai
            initialZoom: 4,
            onMapReady: () {
              _mapReady = true;
              _fitAll();
            },
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.myfamily.gps_tracker',
            ),
            if (_points.length > 1)
              PolylineLayer(polylines: [
                Polyline(
                  points: [for (final p in _points) p.pos],
                  strokeWidth: 4,
                  color: Colors.blue,
                ),
              ]),
            MarkerLayer(markers: [for (final i in order) _marker(i)]),
          ],
        ),
        Positioned(
          right: 4,
          bottom: 4,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            color: Colors.white70,
            child: const Text('© OpenStreetMap contributors',
                style: TextStyle(fontSize: 10, color: Colors.black87)),
          ),
        ),
        if (_points.isNotEmpty)
          Positioned(
            left: 8,
            top: 8,
            child: Chip(
              visualDensity: VisualDensity.compact,
              label: Text('${_points.length} points • pichhle 24 ghante'),
            ),
          ),
        if (_loading) const Center(child: CircularProgressIndicator()),
        if (!_loading && (_error != null || _points.isEmpty))
          Center(
            child: Card(
              margin: const EdgeInsets.all(24),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  _error ??
                      'Pichhle 24 ghante ki history nahi mili.\n'
                          '(History har 5 minute me judti hai, aur tabhi jab unki sharing ON ho.)',
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _timeline() {
    if (_points.isEmpty) {
      return const Center(child: Text('Koi entry nahi'));
    }
    return ListView.builder(
      controller: _scroll,
      itemExtent: _rowHeight,
      itemCount: _points.length,
      itemBuilder: (context, row) {
        final i = _points.length - 1 - row; // nayi sabse upar
        final p = _points[i];
        final sel = i == _selected;
        return ListTile(
          dense: true,
          selected: sel,
          selectedTileColor: Colors.orange.withOpacity(0.15),
          leading: Icon(Icons.circle, size: 14, color: sel ? Colors.orange : Colors.red),
          title: Text(_fmt(p.time),
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
          subtitle: Text(
              '${p.pos.latitude.toStringAsFixed(5)}, ${p.pos.longitude.toStringAsFixed(5)}'
              '${_acc(p.accuracy)}'),
          trailing: const Icon(Icons.my_location, size: 18),
          onTap: () => _select(i),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('History: ${widget.title}'),
        actions: [
          IconButton(
            tooltip: 'Saara path dikhao',
            icon: const Icon(Icons.fit_screen),
            onPressed: _fitAll,
          ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(flex: 6, child: _mapView()),
          const Divider(height: 1),
          Expanded(flex: 4, child: _timeline()),
        ],
      ),
    );
  }
}
