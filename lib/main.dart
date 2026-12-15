// Kiriko Rota - Aşama 1-3: harita, canlı konum, modlar, çevrimdışı harita, rota kaydı ve geçmiş.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:vector_map_tiles/vector_map_tiles.dart';
import 'package:vector_map_tiles_pmtiles/vector_map_tiles_pmtiles.dart';

import 'gecmis.dart';
import 'haritalar.dart';
import 'kayit.dart';

void main() => runApp(const KirikoRotaApp());

const kTuruncu = Color(0xFFFF7A1A); // Kiriko vurgu rengi
const kMavi = Color(0xFF2F80ED); // "sen"

class KirikoRotaApp extends StatelessWidget {
  const KirikoRotaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Kiriko Rota',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorSchemeSeed: kTuruncu,
        scaffoldBackgroundColor: const Color(0xFF101214),
      ),
      home: const HaritaEkrani(),
    );
  }
}

/// Mod haritanın katmanını ve hız birimini değiştirir.
enum Mod { orman, deniz, sehir }

extension ModBilgi on Mod {
  String get ad => switch (this) {
        Mod.orman => 'Orman',
        Mod.deniz => 'Deniz',
        Mod.sehir => 'Şehir',
      };
  IconData get ikon => switch (this) {
        Mod.orman => Icons.forest,
        Mod.deniz => Icons.sailing,
        Mod.sehir => Icons.location_city,
      };
}

class HaritaEkrani extends StatefulWidget {
  const HaritaEkrani({super.key});

  @override
  State<HaritaEkrani> createState() => _HaritaEkraniState();
}

class _HaritaEkraniState extends State<HaritaEkrani> {
  final _harita = MapController();
  StreamSubscription<Position>? _konumAbone;
  StreamSubscription<CompassEvent>? _pusulaAbone;

  Position? _konum;
  double? _yon; // derece, kuzey = 0
  bool _takip = true; // harita konumu izlesin mi
  bool _haritaHazir = false;
  String? _durum; // izin / GPS uyarısı
  Mod _mod = Mod.orman;
  final _depo = HaritaDeposu();
  final _kaydedici = Kaydedici();
  Timer? _saat;

  @override
  void initState() {
    super.initState();
    _baslat();
    _depo.addListener(_yenile);
    _depo.baslat();
    _kaydedici.addListener(_yenile);
    _kaydedici.ac();
    _pusulaAbone = FlutterCompass.events?.listen((e) {
      if (e.heading != null) setState(() => _yon = e.heading);
    });
  }

  Future<void> _baslat() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      setState(() => _durum = 'Konum (GPS) kapalı. Ayarlardan aç.');
      return;
    }
    var izin = await Geolocator.checkPermission();
    if (izin == LocationPermission.denied) {
      izin = await Geolocator.requestPermission();
    }
    if (izin == LocationPermission.denied || izin == LocationPermission.deniedForever) {
      setState(() => _durum = 'Konum izni verilmedi. Uygulama ayarlarından izin ver.');
      return;
    }
    setState(() => _durum = 'Uydular aranıyor…');
    _akisiBaslat();
  }

  /// Kayıt sırasında konum ekran kapalıyken de gelsin diye platform ayarları değişir.
  LocationSettings _ayarlar() {
    final kayit = _kaydedici.kayitta;
    if (Platform.isAndroid) {
      return AndroidSettings(
        accuracy: LocationAccuracy.best,
        distanceFilter: 0,
        intervalDuration: const Duration(seconds: 1),
        foregroundNotificationConfig: kayit
            ? const ForegroundNotificationConfig(
                notificationTitle: 'Kiriko Rota kaydediyor',
                notificationText: 'Rotan ekran kapalıyken de kaydediliyor.',
                enableWakeLock: true,
                setOngoing: true,
              )
            : null,
      );
    }
    if (Platform.isIOS) {
      return AppleSettings(
        accuracy: LocationAccuracy.best,
        distanceFilter: 0,
        activityType: ActivityType.otherNavigation,
        pauseLocationUpdatesAutomatically: false,
        allowBackgroundLocationUpdates: kayit,
        showBackgroundLocationIndicator: kayit,
      );
    }
    return const LocationSettings(accuracy: LocationAccuracy.best, distanceFilter: 0);
  }

  void _akisiBaslat() {
    _konumAbone?.cancel();
    _konumAbone = Geolocator.getPositionStream(locationSettings: _ayarlar()).listen(
      _konumGeldi,
      onError: (_) => setState(() => _durum = 'Konum alınamadı.'),
    );
  }

  void _konumGeldi(Position p) {
    _kaydedici.nokta(p);
    setState(() {
      _konum = p;
      _durum = null;
    });
    if (_takip && _haritaHazir) {
      final zoom = _harita.camera.zoom < 14 ? 16.0 : _harita.camera.zoom;
      _harita.move(LatLng(p.latitude, p.longitude), zoom);
    }
  }

  Future<void> _kayitDugmesi() async {
    if (!_kaydedici.kayitta) {
      await _kaydedici.baslat(_mod.name);
      _akisiBaslat();
      _saat = Timer.periodic(const Duration(seconds: 1), (_) => _yenile());
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Kayıt başladı. Telefonu cebine koyabilirsin.')));
      }
      return;
    }
    final evet = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Kayıt bitirilsin mi?'),
        content: Text('${mesafeYazi(_kaydedici.mesafe, deniz: _mod == Mod.deniz)} · ${sureYazi(_kaydedici.gecen)}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Devam et')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Bitir ve kaydet')),
        ],
      ),
    );
    if (evet != true) return;
    _saat?.cancel();
    final id = await _kaydedici.bitir();
    _akisiBaslat();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(id == null ? 'Kayıt çok kısaydı (20 m altı), kaydedilmedi.' : 'Gezi kaydedildi. Geçmiş\'ten bakabilirsin.'),
      ));
    }
  }

  Widget _yuvarlak(IconData ikon, String ipucu, VoidCallback basinca, {Color? renk}) {
    return IconButton.filled(
      style: IconButton.styleFrom(
        minimumSize: const Size(60, 60),
        backgroundColor: renk ?? const Color(0xF0101214),
        foregroundColor: Colors.white,
        side: const BorderSide(color: Color(0xFF2A2E33)),
      ),
      tooltip: ipucu,
      iconSize: 30,
      icon: Icon(ikon),
      onPressed: basinca,
    );
  }

  void _yenile() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _depo.removeListener(_yenile);
    _kaydedici.removeListener(_yenile);
    _saat?.cancel();
    _konumAbone?.cancel();
    _pusulaAbone?.cancel();
    super.dispose();
  }

  void _konumumaGit() {
    setState(() => _takip = true);
    final p = _konum;
    if (p != null && _haritaHazir) {
      _harita.move(LatLng(p.latitude, p.longitude), math.max(_harita.camera.zoom, 16));
    }
  }

  List<Widget> _katmanlar() {
    const ua = 'com.kiriko.rota';
    if (_depo.cevrimdisi) {
      // Telefondaki paketler: önce genel görünüm, üstüne ayrıntılı paketler
      final idler = _depo.saglayicilar.keys.toList()..sort((a, b) => (a.contains('genel') ? 0 : 1).compareTo(b.contains('genel') ? 0 : 1));
      return [
        for (final id in idler)
          VectorTileLayer(
            key: ValueKey('pm-$id'),
            theme: ProtomapsThemes.lightV4(),
            tileProviders: TileProviders({'protomaps': _depo.saglayicilar[id]!}),
          ),
        if (_mod == Mod.deniz)
          TileLayer(urlTemplate: 'https://tiles.openseamap.org/seamark/{z}/{x}/{y}.png', userAgentPackageName: ua),
      ];
    }
    return switch (_mod) {
      // Topografik: eş yükselti eğrileri ve patikalar
      Mod.orman => [
          TileLayer(urlTemplate: 'https://tile.opentopomap.org/{z}/{x}/{y}.png', userAgentPackageName: ua, maxNativeZoom: 17),
        ],
      // Sokak haritası + OpenSeaMap şamandıra/fener katmanı
      Mod.deniz => [
          TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: ua),
          TileLayer(urlTemplate: 'https://tiles.openseamap.org/seamark/{z}/{x}/{y}.png', userAgentPackageName: ua),
        ],
      Mod.sehir => [
          TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: ua),
        ],
    };
  }

  @override
  Widget build(BuildContext context) {
    final p = _konum;
    final nokta = p == null ? null : LatLng(p.latitude, p.longitude);

    return Scaffold(
      body: Stack(
        children: [
          FlutterMap(
            mapController: _harita,
            options: MapOptions(
              initialCenter: const LatLng(39.0, 35.0),
              initialZoom: 6,
              interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
              onMapReady: () => _haritaHazir = true,
              onPositionChanged: (camera, hasGesture) {
                if (hasGesture && _takip) setState(() => _takip = false);
              },
            ),
            children: [
              ..._katmanlar(),
              if (_kaydedici.iz.length >= 2)
                PolylineLayer(polylines: [
                  Polyline(points: List.of(_kaydedici.iz), color: kTuruncu, strokeWidth: 6, borderColor: Colors.black54, borderStrokeWidth: 2),
                ]),
              if (nokta != null && p != null)
                CircleLayer(circles: [
                  CircleMarker(
                    point: nokta,
                    radius: p.accuracy,
                    useRadiusInMeter: true,
                    color: kMavi.withValues(alpha: 0.12),
                    borderColor: kMavi.withValues(alpha: 0.5),
                    borderStrokeWidth: 1,
                  ),
                ]),
              if (nokta != null)
                MarkerLayer(markers: [
                  Marker(point: nokta, width: 90, height: 90, child: KonumIsareti(yon: _yon)),
                ]),
              RichAttributionWidget(attributions: [
                TextSourceAttribution('OpenStreetMap katkıcıları'),
                if (_depo.cevrimdisi) TextSourceAttribution('Protomaps'),
                if (_mod == Mod.orman) TextSourceAttribution('OpenTopoMap (CC-BY-SA)'),
                if (_mod == Mod.deniz) TextSourceAttribution('OpenSeaMap'),
              ]),
            ],
          ),
          // Üst: mod seçici + durum
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                  Expanded(child: SegmentedButton<Mod>(
                    showSelectedIcon: false,
                    style: SegmentedButton.styleFrom(
                      backgroundColor: const Color(0xE6101214),
                      selectedBackgroundColor: kTuruncu,
                      selectedForegroundColor: Colors.black,
                      minimumSize: const Size(0, 52),
                    ),
                    segments: [
                      for (final m in Mod.values) ButtonSegment(value: m, label: Text(m.ad, maxLines: 1, softWrap: false), icon: Icon(m.ikon, size: 18)),
                    ],
                    selected: {_mod},
                    onSelectionChanged: (s) => setState(() => _mod = s.first),
                  )),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    style: IconButton.styleFrom(
                      minimumSize: const Size(56, 52),
                      backgroundColor: _depo.cevrimdisi ? Colors.green.shade700 : const Color(0xE6101214),
                      foregroundColor: Colors.white,
                    ),
                    tooltip: 'Çevrimdışı haritalar',
                    icon: Icon(_depo.cevrimdisi ? Icons.offline_pin : Icons.layers),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => HaritalarSayfasi(depo: _depo)),
                    ),
                  ),
                  ]),
                  if (_durum != null) ...[
                    const SizedBox(height: 8),
                    DurumBandi(metin: _durum!),
                  ],
                ],
              ),
            ),
          ),
          // Alt: büyük değerler
          Align(
            alignment: Alignment.bottomCenter,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(children: [
                  _yuvarlak(Icons.history, 'Geçmiş', () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => GecmisSayfasi(kaydedici: _kaydedici, depo: _depo)),
                      )),
                  const Spacer(),
                  KayitDugmesi(kayitta: _kaydedici.kayitta, basinca: _kayitDugmesi),
                  const Spacer(),
                  _yuvarlak(_takip ? Icons.my_location : Icons.location_searching, 'Konumuma git', _konumumaGit,
                      renk: _takip ? kMavi : null),
                ]),
              ),
              BilgiPaneli(konum: p, mod: _mod, yon: _yon, kaydedici: _kaydedici),
            ]),
          ),
        ],
      ),
    );
  }
}

/// Mavi nokta + baktığın yönü gösteren koni.
class KonumIsareti extends StatelessWidget {
  const KonumIsareti({super.key, this.yon});
  final double? yon;

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _IsaretRessam(yon));
}

class _IsaretRessam extends CustomPainter {
  _IsaretRessam(this.yon);
  final double? yon;

  @override
  void paint(Canvas canvas, Size size) {
    final m = size.center(Offset.zero);
    if (yon != null) {
      final aci = (yon! - 90) * math.pi / 180; // canvas'ta 0 = doğu
      const yari = 30 * math.pi / 180;
      final r = size.width / 2;
      final koni = Path()
        ..moveTo(m.dx, m.dy)
        ..arcTo(Rect.fromCircle(center: m, radius: r), aci - yari, 2 * yari, false)
        ..close();
      canvas.drawPath(
        koni,
        Paint()
          ..shader = RadialGradient(colors: [kMavi.withValues(alpha: 0.55), kMavi.withValues(alpha: 0)])
              .createShader(Rect.fromCircle(center: m, radius: r)),
      );
    }
    canvas.drawCircle(m, 11, Paint()..color = Colors.white);
    canvas.drawCircle(m, 8, Paint()..color = kMavi);
  }

  @override
  bool shouldRepaint(_IsaretRessam old) => old.yon != yon;
}

class DurumBandi extends StatelessWidget {
  const DurumBandi({super.key, required this.metin});
  final String metin;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(color: const Color(0xE6332211), borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        const Icon(Icons.satellite_alt, color: kTuruncu),
        const SizedBox(width: 10),
        Expanded(child: Text(metin, style: const TextStyle(fontSize: 15))),
      ]),
    );
  }
}

/// Hız, yükseklik, doğruluk ve koordinatlar - bir bakışta okunacak büyüklükte.
class BilgiPaneli extends StatelessWidget {
  const BilgiPaneli({super.key, required this.konum, required this.mod, required this.yon, required this.kaydedici});
  final Position? konum;
  final Kaydedici kaydedici;
  final Mod mod;
  final double? yon;

  @override
  Widget build(BuildContext context) {
    final p = konum;
    final hizMs = (p?.speed ?? 0) < 0 ? 0.0 : (p?.speed ?? 0);
    final deniz = mod == Mod.deniz;
    final hiz = deniz ? hizMs * 1.943844 : hizMs * 3.6;
    final koordinat = p == null ? '—' : '${p.latitude.toStringAsFixed(6)}, ${p.longitude.toStringAsFixed(6)}';

    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.all(12),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
        decoration: BoxDecoration(
          color: const Color(0xF0101214),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFF2A2E33)),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (kaydedici.kayitta)
            Row(children: [
              Deger(etiket: 'HIZ', deger: p == null ? '—' : hiz.toStringAsFixed(deniz ? 1 : 0), birim: deniz ? 'knot' : 'km/s'),
              Deger(etiket: 'MESAFE', deger: mesafeYazi(kaydedici.mesafe, deniz: deniz).split(' ').first, birim: mesafeYazi(kaydedici.mesafe, deniz: deniz).split(' ').last),
              Deger(etiket: 'SÜRE', deger: sureYazi(kaydedici.gecen), birim: 'kayıtta', vurgu: true),
              Deger(etiket: 'YÜKSEKLİK', deger: p == null ? '—' : p.altitude.toStringAsFixed(0), birim: 'm'),
            ])
          else
          Row(children: [
            Deger(etiket: 'HIZ', deger: p == null ? '—' : hiz.toStringAsFixed(deniz ? 1 : 0), birim: deniz ? 'knot' : 'km/s'),
            Deger(etiket: 'YÜKSEKLİK', deger: p == null ? '—' : p.altitude.toStringAsFixed(0), birim: 'm'),
            Deger(etiket: 'YÖN', deger: yon == null ? '—' : '${((yon! + 360) % 360).toStringAsFixed(0)}°', birim: _pusulaYazi(yon)),
            Deger(etiket: 'DOĞRULUK', deger: p == null ? '—' : p.accuracy.toStringAsFixed(0), birim: 'm'),
          ]),
          const Divider(height: 18, color: Color(0xFF2A2E33)),
          InkWell(
            onTap: p == null
                ? null
                : () {
                    Clipboard.setData(ClipboardData(text: koordinat));
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Koordinat kopyalandı')));
                  },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                const Icon(Icons.pin_drop, size: 18, color: Colors.white70),
                const SizedBox(width: 8),
                Expanded(child: Text(koordinat, style: const TextStyle(fontSize: 16, fontFeatures: [FontFeature.tabularFigures()]))),
                const Icon(Icons.copy, size: 16, color: Colors.white54),
              ]),
            ),
          ),
        ]),
      ),
    );
  }

  static String _pusulaYazi(double? d) {
    if (d == null) return '';
    const yonler = ['K', 'KD', 'D', 'GD', 'G', 'GB', 'B', 'KB'];
    return yonler[(((d + 360) % 360) / 45).round() % 8];
  }
}

class Deger extends StatelessWidget {
  const Deger({super.key, required this.etiket, required this.deger, required this.birim, this.vurgu = false});
  final String etiket, deger, birim;
  final bool vurgu;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(children: [
        Text(etiket, style: const TextStyle(fontSize: 11, letterSpacing: 1, color: Colors.white54)),
        const SizedBox(height: 2),
        Text(deger, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])),
        Text(birim, style: TextStyle(fontSize: 12, color: vurgu ? kTuruncu : Colors.white70)),
      ]),
    );
  }
}

/// Büyük turuncu kayıt düğmesi: kayıtta kare (durdur) simgesi ve nabız halkası.
class KayitDugmesi extends StatelessWidget {
  const KayitDugmesi({super.key, required this.kayitta, required this.basinca});
  final bool kayitta;
  final VoidCallback basinca;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: kayitta ? 'Kaydı bitir' : 'Kaydı başlat',
      child: GestureDetector(
        onTap: basinca,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          width: 80,
          height: 80,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: kayitta ? const Color(0xFF101214) : kTuruncu,
            border: Border.all(color: kTuruncu, width: 5),
            boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 10, offset: Offset(0, 3))],
          ),
          child: Center(
            child: kayitta
                ? Container(width: 28, height: 28, decoration: BoxDecoration(color: kTuruncu, borderRadius: BorderRadius.circular(6)))
                : const Icon(Icons.fiber_manual_record, color: Colors.white, size: 40),
          ),
        ),
      ),
    );
  }
}
