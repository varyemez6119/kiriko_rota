// Kiriko Rota - Aşama 3: geçmiş geziler, gezi detayı, GPX paylaşımı.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:vector_map_tiles/vector_map_tiles.dart';
import 'package:vector_map_tiles_pmtiles/vector_map_tiles_pmtiles.dart';

import 'haritalar.dart';
import 'kayit.dart';

const _aylar = ['Ocak', 'Şubat', 'Mart', 'Nisan', 'Mayıs', 'Haziran', 'Temmuz', 'Ağustos', 'Eylül', 'Ekim', 'Kasım', 'Aralık'];
const _gunler = ['Pazartesi', 'Salı', 'Çarşamba', 'Perşembe', 'Cuma', 'Cumartesi', 'Pazar'];

String gunBaslik(DateTime d) {
  final bugun = DateTime.now();
  final fark = DateTime(bugun.year, bugun.month, bugun.day).difference(DateTime(d.year, d.month, d.day)).inDays;
  if (fark == 0) return 'Bugün';
  if (fark == 1) return 'Dün';
  return '${d.day} ${_aylar[d.month - 1]} ${d.year}, ${_gunler[d.weekday - 1]}';
}

String saat(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

IconData modIkon(String m) => switch (m) {
      'deniz' => Icons.sailing,
      'sehir' => Icons.location_city,
      _ => Icons.forest,
    };

class GecmisSayfasi extends StatefulWidget {
  const GecmisSayfasi({super.key, required this.kaydedici, required this.depo, required this.onTakip});
  final Kaydedici kaydedici;
  final HaritaDeposu depo;
  final void Function(List<LatLng> rota, String ad) onTakip;

  @override
  State<GecmisSayfasi> createState() => _GecmisSayfasiState();
}

class _GecmisSayfasiState extends State<GecmisSayfasi> {
  late Future<List<Gezi>> _geziler;

  @override
  void initState() {
    super.initState();
    _geziler = widget.kaydedici.geziler();
  }

  void _yenile() => setState(() => _geziler = widget.kaydedici.geziler());

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Geçmiş')),
      body: FutureBuilder<List<Gezi>>(
        future: _geziler,
        builder: (context, s) {
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          final liste = s.data!;
          if (liste.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text('Henüz kayıt yok.\nHaritadaki turuncu düğmeyle ilk geziyi kaydet.',
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 17, color: Colors.white70)),
              ),
            );
          }
          // Günlere göre grupla
          final gruplar = <String, List<Gezi>>{};
          for (final g in liste) {
            gruplar.putIfAbsent(gunBaslik(g.baslangic), () => []).add(g);
          }
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              for (final e in gruplar.entries) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
                  child: Row(children: [
                    Text(e.key, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                    const Spacer(),
                    Text(mesafeYazi(e.value.fold(0.0, (t, g) => t + g.mesafe)), style: const TextStyle(color: Colors.white70)),
                  ]),
                ),
                for (final g in e.value)
                  Card(
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      leading: Icon(modIkon(g.mod), size: 30),
                      title: Text('${saat(g.baslangic)} – ${g.bitis == null ? '' : saat(g.bitis!)}',
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                      subtitle: Text('${mesafeYazi(g.mesafe, deniz: g.mod == 'deniz')} · ${sureYazi(g.sure)}'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        await Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => GeziDetay(gezi: g, kaydedici: widget.kaydedici, depo: widget.depo, onTakip: widget.onTakip),
                        ));
                        _yenile();
                      },
                    ),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }
}

class GeziDetay extends StatefulWidget {
  const GeziDetay({super.key, required this.gezi, required this.kaydedici, required this.depo, required this.onTakip});
  final Gezi gezi;
  final Kaydedici kaydedici;
  final HaritaDeposu depo;
  final void Function(List<LatLng> rota, String ad) onTakip;

  @override
  State<GeziDetay> createState() => _GeziDetayState();
}

class _GeziDetayState extends State<GeziDetay> {
  List<Nokta>? _noktalar;

  @override
  void initState() {
    super.initState();
    widget.kaydedici.noktalar(widget.gezi.id).then((n) => setState(() => _noktalar = n));
  }

  /// Hıza göre renk: yavaş mavi -> hızlı kırmızı
  Color _renk(double hiz, double enYuksek) {
    final o = enYuksek <= 0 ? 0.0 : (hiz / enYuksek).clamp(0.0, 1.0);
    return HSVColor.fromAHSV(1, 220 - 220 * o, 0.85, 0.95).toColor();
  }

  List<Polyline> _cizgiler(List<Nokta> n) {
    if (n.length < 2) return [];
    final enYuksek = n.map((e) => e.hiz).reduce((a, b) => a > b ? a : b);
    final sonuc = <Polyline>[];
    var parca = <LatLng>[n.first.konum];
    var renk = _renk(n.first.hiz, enYuksek);
    for (var i = 1; i < n.length; i++) {
      final r = _renk(n[i].hiz, enYuksek);
      parca.add(n[i].konum);
      if (r.toARGB32() != renk.toARGB32() && parca.length >= 2) {
        sonuc.add(Polyline(points: parca, color: renk, strokeWidth: 6));
        parca = [n[i].konum];
        renk = r;
      }
    }
    if (parca.length >= 2) sonuc.add(Polyline(points: parca, color: renk, strokeWidth: 6));
    return sonuc;
  }

  Future<void> _gpxPaylas() async {
    final n = _noktalar;
    if (n == null || n.isEmpty) return;
    final g = widget.gezi;
    final b = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
      ..writeln('<gpx version="1.1" creator="Kiriko Rota" xmlns="http://www.topografix.com/GPX/1/1">')
      ..writeln('<trk><name>Kiriko Rota ${g.baslangic.toIso8601String()}</name><trkseg>');
    for (final p in n) {
      b.writeln('<trkpt lat="${p.lat}" lon="${p.lon}"><ele>${p.alt.toStringAsFixed(1)}</ele>'
          '<time>${p.t.toUtc().toIso8601String()}</time></trkpt>');
    }
    b.writeln('</trkseg></trk></gpx>');
    final klasor = await getTemporaryDirectory();
    final ad = 'kiriko-rota-${g.baslangic.year}${g.baslangic.month.toString().padLeft(2, '0')}'
        '${g.baslangic.day.toString().padLeft(2, '0')}-${saat(g.baslangic).replaceAll(':', '')}.gpx';
    final f = File('${klasor.path}/$ad');
    await f.writeAsString(b.toString());
    await SharePlus.instance.share(ShareParams(files: [XFile(f.path)], subject: 'Kiriko Rota gezisi'));
  }

  Future<void> _sil() async {
    final evet = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Gezi silinsin mi?'),
        content: const Text('Bu gezinin tüm noktaları silinir, geri alınamaz.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Vazgeç')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Sil')),
        ],
      ),
    );
    if (evet == true) {
      await widget.kaydedici.sil(widget.gezi.id);
      if (mounted) Navigator.pop(context);
    }
  }

  List<Widget> _altlik() {
    final d = widget.depo;
    if (d.cevrimdisi) {
      return [
        for (final p in d.saglayicilar.values)
          VectorTileLayer(theme: ProtomapsThemes.lightV4(), tileProviders: TileProviders({'protomaps': p})),
      ];
    }
    return [TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.kiriko.rota')];
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.gezi;
    final n = _noktalar;
    final deniz = g.mod == 'deniz';
    double hiz(double ms) => deniz ? ms * 1.943844 : ms * 3.6;
    final birim = deniz ? 'knot' : 'km/s';
    return Scaffold(
      appBar: AppBar(
        title: Text(gunBaslik(g.baslangic)),
        actions: [
          IconButton(icon: const Icon(Icons.ios_share), tooltip: 'GPX paylaş', onPressed: _gpxPaylas),
          IconButton(icon: const Icon(Icons.delete_outline), tooltip: 'Sil', onPressed: _sil),
        ],
      ),
      body: n == null
          ? const Center(child: CircularProgressIndicator())
          : Column(children: [
              Expanded(
                child: n.length < 2
                    ? const Center(child: Text('Bu gezide yeterli nokta yok.'))
                    : FlutterMap(
                        options: MapOptions(
                          initialCameraFit: CameraFit.bounds(
                            bounds: LatLngBounds.fromPoints(n.map((e) => e.konum).toList()),
                            padding: const EdgeInsets.all(48),
                          ),
                        ),
                        children: [
                          ..._altlik(),
                          PolylineLayer(polylines: _cizgiler(n)),
                          MarkerLayer(markers: [
                            Marker(point: n.first.konum, width: 28, height: 28, child: const _Isaret(Colors.green, Icons.play_arrow)),
                            Marker(point: n.last.konum, width: 28, height: 28, child: const _Isaret(Colors.red, Icons.stop)),
                          ]),
                        ],
                      ),
              ),
              if (n.length >= 2)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                  child: Row(children: [
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(minimumSize: const Size(0, 52), backgroundColor: Colors.green.shade700),
                        icon: const Icon(Icons.u_turn_left),
                        label: const Text('Geri dön (başlangıca)'),
                        onPressed: () {
                          widget.onTakip(n.reversed.map((e) => e.konum).toList(), 'Gezinin başlangıcı');
                          Navigator.of(context).popUntil((r) => r.isFirst);
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
                        icon: const Icon(Icons.route),
                        label: const Text('Aynı rotayı izle'),
                        onPressed: () {
                          widget.onTakip(n.map((e) => e.konum).toList(), 'Gezinin bitişi');
                          Navigator.of(context).popUntil((r) => r.isFirst);
                        },
                      ),
                    ),
                  ]),
                ),
              Container(
                color: const Color(0xFF15181B),
                padding: const EdgeInsets.fromLTRB(12, 14, 12, 24),
                child: SafeArea(
                  top: false,
                  child: Wrap(
                    alignment: WrapAlignment.spaceAround,
                    runSpacing: 14,
                    children: [
                      _Kutu('MESAFE', mesafeYazi(g.mesafe, deniz: deniz)),
                      _Kutu('SÜRE', sureYazi(g.sure)),
                      _Kutu('ORT. HIZ', '${hiz(g.ortHiz).toStringAsFixed(1)} $birim'),
                      _Kutu('EN YÜKSEK', '${hiz(g.maxHiz).toStringAsFixed(1)} $birim'),
                      _Kutu('TIRMANIŞ', '${g.tirmanis.toStringAsFixed(0)} m'),
                      _Kutu('SAAT', '${saat(g.baslangic)}–${g.bitis == null ? '' : saat(g.bitis!)}'),
                    ],
                  ),
                ),
              ),
            ]),
    );
  }
}

class _Isaret extends StatelessWidget {
  const _Isaret(this.renk, this.ikon);
  final Color renk;
  final IconData ikon;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(color: renk, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2)),
        child: Icon(ikon, color: Colors.white, size: 16),
      );
}

class _Kutu extends StatelessWidget {
  const _Kutu(this.etiket, this.deger);
  final String etiket, deger;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 110,
        child: Column(children: [
          Text(etiket, style: const TextStyle(fontSize: 11, letterSpacing: 1, color: Colors.white54)),
          const SizedBox(height: 2),
          Text(deger, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        ]),
      );
}
