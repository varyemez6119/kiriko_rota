// Kiriko Rota - Aşama 1-3: harita, canlı konum, modlar, çevrimdışı harita, rota kaydı ve geçmiş.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:vector_map_tiles/vector_map_tiles.dart';

import 'gecmis.dart';
import 'haritalar.dart';
import 'kayit.dart';
import 'navigasyon.dart';
import 'tema.dart';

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
  late final Gezgin _gezgin = Gezgin(_kaydedici);
  Timer? _saat;

  @override
  void initState() {
    super.initState();
    _baslat();
    _depo.addListener(_yenile);
    _depo.baslat();
    _kaydedici.addListener(_yenile);
    _kaydedici.ac().then((_) => _gezgin.yukle());
    _gezgin.addListener(_yenile);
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
    final olay = _gezgin.konum(p);
    if (olay != null) _navUyari(olay);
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
      await _izinleriSor();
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

  void _navUyari(NavOlay olay) {
    HapticFeedback.vibrate();
    Future.delayed(const Duration(milliseconds: 400), HapticFeedback.vibrate);
    final metin = switch (olay) {
      NavOlay.vardin => '${_gezgin.hedefAd}: vardın!',
      NavOlay.saptin => 'Rotadan çıktın! Yeşil çizgiye dön.',
    };
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(metin, style: const TextStyle(fontSize: 17)),
      backgroundColor: olay == NavOlay.vardin ? Colors.green.shade800 : Colors.red.shade800,
      duration: const Duration(seconds: 6),
    ));
  }

  /// İlk kayıtta: bildirim izni ve Samsung pil kısıtlamasından muafiyet.
  Future<void> _izinleriSor() async {
    if (!Platform.isAndroid) return;
    await Permission.notification.request();
    if (await Permission.ignoreBatteryOptimizations.isGranted) return;
    if (!mounted) return;
    final tamam = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Ekran kapalıyken kayıt'),
        content: const Text(
            'Samsung, pil tasarrufu için arka planda çalışan uygulamaları uyutabilir. Kayıt kesilmesin diye '
            'bir sonraki ekranda Kiriko Rota\'nın pil kısıtlamasını kaldırmana izin ver.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Şimdi değil')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Tamam')),
        ],
      ),
    );
    if (tamam == true) await Permission.ignoreBatteryOptimizations.request();
  }

  Future<void> _smsGonder() async {
    final p = _konum;
    if (p == null) return;
    final lat = p.latitude.toStringAsFixed(5), lon = p.longitude.toStringAsFixed(5);
    final simdi = DateTime.now();
    final metin = 'Kiriko Rota konumum: $lat, $lon (±${p.accuracy.toStringAsFixed(0)} m, '
        'saat ${simdi.hour.toString().padLeft(2, '0')}:${simdi.minute.toString().padLeft(2, '0')}). '
        'Harita: https://maps.google.com/?q=$lat,$lon';
    final ok = await launchUrl(Uri(scheme: 'sms', path: '', query: 'body=${Uri.encodeComponent(metin)}'));
    if (!ok && mounted) {
      await Clipboard.setData(ClipboardData(text: metin));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('SMS açılamadı; mesaj panoya kopyalandı.')));
    }
  }

  Future<void> _isaretDiyalogu(LatLng yer) async {
    final ad = TextEditingController();
    var tur = 'arac';
    final kaydet = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, ayarla) => AlertDialog(
          title: const Text('Buraya işaret koy'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final e in isaretTurleri.entries)
                ChoiceChip(
                  avatar: Icon(e.value.$2, size: 18),
                  label: Text(e.value.$1),
                  selected: tur == e.key,
                  onSelected: (_) => ayarla(() => tur = e.key),
                ),
            ]),
            const SizedBox(height: 12),
            TextField(controller: ad, decoration: const InputDecoration(labelText: 'Ad (isteğe bağlı)')),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Vazgeç')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Kaydet')),
          ],
        ),
      ),
    );
    if (kaydet == true) {
      final isim = ad.text.trim().isEmpty ? isaretTurleri[tur]!.$1 : ad.text.trim();
      await _gezgin.ekle(isim, tur, yer);
    }
  }

  void _isaretSecildi(Isaret i) {
    final p = _konum;
    final uzaklik = p == null ? null : Geolocator.distanceBetween(p.latitude, p.longitude, i.konum.latitude, i.konum.longitude);
    showModalBottomSheet(
      context: context,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Icon(isaretIkon(i.tur), size: 32),
              const SizedBox(width: 12),
              Expanded(child: Text(i.ad, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
              if (uzaklik != null) Text(mesafeYazi(uzaklik), style: const TextStyle(fontSize: 18)),
            ]),
            const SizedBox(height: 16),
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 56)),
              icon: const Icon(Icons.navigation),
              label: const Text('Buraya götür', style: TextStyle(fontSize: 18)),
              onPressed: () {
                Navigator.pop(c);
                _gezgin.hedefle(i.konum, i.ad);
                _konumumaGit();
              },
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
              icon: const Icon(Icons.delete_outline),
              label: const Text('İşareti sil'),
              onPressed: () {
                Navigator.pop(c);
                _gezgin.sil(i);
              },
            ),
          ]),
        ),
      ),
    );
  }

  void _yerMenusu() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 56)),
              icon: const Icon(Icons.add_location_alt),
              label: const Text('Bulunduğum yere işaret koy', style: TextStyle(fontSize: 17)),
              onPressed: _konum == null
                  ? null
                  : () {
                      Navigator.pop(c);
                      _isaretDiyalogu(LatLng(_konum!.latitude, _konum!.longitude));
                    },
            ),
            if (_kaydedici.kayitta && _kaydedici.iz.length >= 2) ...[
              const SizedBox(height: 8),
              FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 56), backgroundColor: Colors.green.shade700),
                icon: const Icon(Icons.u_turn_left),
                label: const Text('Kaydın başladığı yere geri dön', style: TextStyle(fontSize: 17)),
                onPressed: () {
                  Navigator.pop(c);
                  final rota = _kaydedici.iz.reversed.toList();
                  _gezgin.hedefle(rota.last, 'Başlangıç noktası', rota: rota);
                  _konumumaGit();
                },
              ),
            ],
            const SizedBox(height: 4),
            const Text('İpucu: haritada bir yere uzun basarak da işaret koyabilirsin.', style: TextStyle(color: Colors.white54)),
            if (_gezgin.isaretler.isNotEmpty) ...[
              const Divider(height: 24),
              const Text('İşaretlerim', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 300),
                child: ListView(shrinkWrap: true, children: [
                  for (final i in _gezgin.isaretler)
                    ListTile(
                      leading: Icon(isaretIkon(i.tur)),
                      title: Text(i.ad),
                      subtitle: _konum == null
                          ? null
                          : Text(mesafeYazi(Geolocator.distanceBetween(
                              _konum!.latitude, _konum!.longitude, i.konum.latitude, i.konum.longitude))),
                      trailing: const Icon(Icons.navigation),
                      onTap: () {
                        Navigator.pop(c);
                        _gezgin.hedefle(i.konum, i.ad);
                        _konumumaGit();
                      },
                    ),
                ]),
              ),
            ],
          ]),
        ),
      ),
    );
  }

  /// Geçmiş, işaret, kayıt ve konum düğmeleri. Yatayda sola toplanır.
  Widget _kontroller({required bool yatay}) {
    return Row(mainAxisSize: yatay ? MainAxisSize.min : MainAxisSize.max, children: [
                  _yuvarlak(Icons.history, 'Geçmiş', () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => GecmisSayfasi(
                            kaydedici: _kaydedici,
                            depo: _depo,
                            onTakip: (rota, ad) {
                              _gezgin.hedefle(rota.last, ad, rota: rota);
                              _konumumaGit();
                            },
                          ),
                        ),
                      )),
                  const SizedBox(width: 10),
                  _yuvarlak(Icons.add_location_alt, 'Yerler ve geri dönüş', _yerMenusu),
                  if (yatay) const SizedBox(width: 14) else const Spacer(),
                  KayitDugmesi(kayitta: _kaydedici.kayitta, basinca: _kayitDugmesi),
                  if (yatay) const SizedBox(width: 14) else const Spacer(),
                  _yuvarlak(_takip ? Icons.my_location : Icons.location_searching, 'Konumuma git', _konumumaGit,
                      renk: _takip ? kMavi : null),
    ]);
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
    _gezgin.removeListener(_yenile);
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
      // Ayrıntılı paket Türkiye'nin tamamını kapsıyor: varsa genel paketi ayrıca çizme (çift iş, yavaşlık)
      var idler = _depo.saglayicilar.keys.toList();
      if (idler.any((i) => !i.contains('genel'))) idler = idler.where((i) => !i.contains('genel')).toList();
      return [
        for (final id in idler)
          VectorTileLayer(
            key: ValueKey('pm-$id'),
            theme: kirikoTemasi(),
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
    final ekran = MediaQuery.sizeOf(context);
    final yatay = ekran.width > ekran.height;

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
              onLongPress: (_, yer) => _isaretDiyalogu(yer),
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
              if (_gezgin.takip.length >= 2)
                PolylineLayer(polylines: [
                  Polyline(points: _gezgin.takip, color: Colors.greenAccent, strokeWidth: 6, borderColor: Colors.black54, borderStrokeWidth: 2),
                ]),
              if (_gezgin.hedef != null && nokta != null)
                PolylineLayer(polylines: [
                  Polyline(
                    points: [nokta, _gezgin.hedef!],
                    color: Colors.greenAccent,
                    strokeWidth: 3,
                    pattern: StrokePattern.dashed(segments: const [12, 10]),
                  ),
                ]),
              MarkerLayer(markers: [
                for (final i in _gezgin.isaretler)
                  Marker(
                    point: i.konum,
                    width: 44,
                    height: 44,
                    child: GestureDetector(
                      onTap: () => _isaretSecildi(i),
                      child: Container(
                        decoration: BoxDecoration(
                          color: _gezgin.hedef == i.konum ? Colors.green.shade700 : const Color(0xFF8E44AD),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                        child: Icon(isaretIkon(i.tur), color: Colors.white, size: 24),
                      ),
                    ),
                  ),
                if (_gezgin.hedef != null && !_gezgin.isaretler.any((i) => i.konum == _gezgin.hedef))
                  Marker(point: _gezgin.hedef!, width: 44, height: 44, alignment: Alignment.topCenter,
                      child: const Icon(Icons.flag, color: Colors.greenAccent, size: 40)),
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
          Align(
            alignment: Alignment.topLeft,
            child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: yatay ? ekran.width - 300 : double.infinity),
            child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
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
                  if (_gezgin.hedef != null) ...[
                    const SizedBox(height: 8),
                    HedefKarti(gezgin: _gezgin, bakis: _yon, kapat: _gezgin.birak),
                  ],
                  if (p != null && _mod != Mod.sehir) ...[
                    const SizedBox(height: 8),
                    Align(alignment: Alignment.centerLeft, child: GunesCipi(lat: p.latitude, lon: p.longitude)),
                  ],
                ],
              ),
            ),
          ))),
          // Alt: büyük değerler
          if (yatay) ...[
            Align(
              alignment: Alignment.bottomLeft,
              child: SafeArea(
                child: Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), child: _kontroller(yatay: true)),
              ),
            ),
            Align(
              alignment: Alignment.topRight,
              child: SizedBox(
                width: 260,
                child: BilgiPaneli(konum: p, mod: _mod, yon: _yon, kaydedici: _kaydedici, onSms: _smsGonder, kompakt: true),
              ),
            ),
          ] else
            Align(
              alignment: Alignment.bottomCenter,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: _kontroller(yatay: false)),
                BilgiPaneli(konum: p, mod: _mod, yon: _yon, kaydedici: _kaydedici, onSms: _smsGonder),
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
  const BilgiPaneli({
    super.key,
    required this.konum,
    required this.mod,
    required this.yon,
    required this.kaydedici,
    required this.onSms,
    this.kompakt = false,
  });
  final Position? konum;
  final Kaydedici kaydedici;
  final VoidCallback onSms;
  final Mod mod;
  final double? yon;

  /// Yatay ekranda sağda dar sütun olarak gösterilir.
  final bool kompakt;

  @override
  Widget build(BuildContext context) {
    final p = konum;
    final hizMs = (p?.speed ?? 0) < 0 ? 0.0 : (p?.speed ?? 0);
    final deniz = mod == Mod.deniz;
    final hiz = deniz ? hizMs * 1.943844 : hizMs * 3.6;
    final koordinat = p == null ? '—' : '${p.latitude.toStringAsFixed(6)}, ${p.longitude.toStringAsFixed(6)}';
    final boyut = kompakt ? 24.0 : 30.0;
    final mesafe = mesafeYazi(kaydedici.mesafe, deniz: deniz).split(' ');

    final degerler = kaydedici.kayitta
        ? [
            Deger(etiket: 'HIZ', deger: p == null ? '—' : hiz.toStringAsFixed(deniz ? 1 : 0), birim: deniz ? 'knot' : 'km/s', boyut: boyut),
            Deger(etiket: 'MESAFE', deger: mesafe.first, birim: mesafe.last, boyut: boyut),
            Deger(etiket: 'SÜRE', deger: sureYazi(kaydedici.gecen), birim: 'kayıtta', vurgu: true, boyut: boyut),
            Deger(etiket: 'YÜKSEKLİK', deger: p == null ? '—' : p.altitude.toStringAsFixed(0), birim: 'm', boyut: boyut),
          ]
        : [
            Deger(etiket: 'HIZ', deger: p == null ? '—' : hiz.toStringAsFixed(deniz ? 1 : 0), birim: deniz ? 'knot' : 'km/s', boyut: boyut),
            Deger(etiket: 'YÜKSEKLİK', deger: p == null ? '—' : p.altitude.toStringAsFixed(0), birim: 'm', boyut: boyut),
            Deger(etiket: 'YÖN', deger: yon == null ? '—' : '${((yon! + 360) % 360).toStringAsFixed(0)}°', birim: _pusulaYazi(yon), boyut: boyut),
            Deger(etiket: 'DOĞRULUK', deger: p == null ? '—' : p.accuracy.toStringAsFixed(0), birim: 'm', boyut: boyut),
          ];

    final kopyala = InkWell(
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
          Expanded(
            child: Text(koordinat,
                style: TextStyle(fontSize: kompakt ? 14 : 16, fontFeatures: const [FontFeature.tabularFigures()])),
          ),
          const Icon(Icons.copy, size: 16, color: Colors.white54),
        ]),
      ),
    );
    final sms = FilledButton.tonalIcon(
      onPressed: p == null ? null : onSms,
      icon: const Icon(Icons.sms),
      label: const Text('Konum SMS'),
    );

    return SafeArea(
      top: kompakt,
      child: Container(
        margin: const EdgeInsets.all(12),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        decoration: BoxDecoration(
          color: const Color(0xF0101214),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFF2A2E33)),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (kompakt) ...[
            Row(children: [degerler[0], degerler[1]]),
            const SizedBox(height: 8),
            Row(children: [degerler[2], degerler[3]]),
          ] else
            Row(children: degerler),
          const Divider(height: 18, color: Color(0xFF2A2E33)),
          if (kompakt) ...[
            kopyala,
            const SizedBox(height: 6),
            sms,
          ] else
            Row(children: [Expanded(child: kopyala), const SizedBox(width: 8), sms]),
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
  const Deger({super.key, required this.etiket, required this.deger, required this.birim, this.vurgu = false, this.boyut = 30});
  final String etiket, deger, birim;
  final bool vurgu;
  final double boyut;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(children: [
        Text(etiket, style: const TextStyle(fontSize: 11, letterSpacing: 1, color: Colors.white54)),
        const SizedBox(height: 2),
        FittedBox(fit: BoxFit.scaleDown, child: Text(deger, style: TextStyle(fontSize: boyut, fontWeight: FontWeight.w700, fontFeatures: const [FontFeature.tabularFigures()]))),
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
