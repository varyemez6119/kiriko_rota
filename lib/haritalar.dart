// Kiriko Rota - Aşama 2: çevrimdışı harita paketleri (Protomaps PMTiles).
//
// Paketler GitHub'da "haritalar" sürümünde yayınlanır (bkz. .github/workflows/haritalar.yml).
// Uygulama listeyi oradan okur, seçilen paketi telefona indirir ve internetsiz gösterir.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:vector_map_tiles_pmtiles/vector_map_tiles_pmtiles.dart';

const _depo = 'varyemez6119/kiriko_rota';
const _katalogUrl = 'https://github.com/$_depo/releases/download/haritalar/katalog.json';

class HaritaPaketi {
  HaritaPaketi({required this.id, required this.ad, required this.boyut, required this.url, required this.maxzoom});
  final String id, ad, url;
  final int boyut; // bayt
  final int maxzoom;

  factory HaritaPaketi.json(Map<String, dynamic> j) => HaritaPaketi(
        id: j['id'] as String,
        ad: j['ad'] as String,
        boyut: (j['boyut'] as num).toInt(),
        maxzoom: (j['maxzoom'] as num).toInt(),
        url: 'https://github.com/$_depo/releases/download/haritalar/${j['id']}.pmtiles',
      );
}

String boyutYazi(int b) {
  if (b >= 1 << 30) return '${(b / (1 << 30)).toStringAsFixed(1)} GB';
  return '${(b / (1 << 20)).toStringAsFixed(0)} MB';
}

/// İndirilen paketleri ve haritada gösterilecek sağlayıcıları tutar.
class HaritaDeposu extends ChangeNotifier {
  List<HaritaPaketi> katalog = [];
  String? katalogHata;
  bool katalogYukleniyor = false;

  /// id -> indirme ilerlemesi (0..1)
  final Map<String, double> indiriliyor = {};

  /// id -> haritada kullanılan sağlayıcı (indirilmiş paketler)
  final Map<String, PmTilesVectorTileProvider> saglayicilar = {};

  /// Çevrimdışı harita açık mı (açıksa internet haritası yerine paketler çizilir)
  bool cevrimdisi = false;

  late Directory _klasor;

  Future<void> baslat() async {
    final belge = await getApplicationDocumentsDirectory();
    _klasor = Directory('${belge.path}/haritalar');
    await _klasor.create(recursive: true);
    for (final f in _klasor.listSync().whereType<File>().where((f) => f.path.endsWith('.pmtiles'))) {
      final id = f.uri.pathSegments.last.replaceAll('.pmtiles', '');
      await _yukle(id, f.path);
    }
    cevrimdisi = saglayicilar.isNotEmpty;
    notifyListeners();
  }

  Future<void> _yukle(String id, String yol) async {
    try {
      saglayicilar[id] = await PmTilesVectorTileProvider.fromSource(yol);
    } catch (_) {
      // Bozuk dosya: sil, tekrar indirilebilsin
      File(yol).deleteSync();
    }
  }

  bool indirildi(String id) => saglayicilar.containsKey(id);

  Future<void> katalogGetir() async {
    katalogYukleniyor = true;
    katalogHata = null;
    notifyListeners();
    try {
      final r = await http.get(Uri.parse(_katalogUrl));
      if (r.statusCode != 200) throw 'HTTP ${r.statusCode}';
      final liste = (jsonDecode(utf8.decode(r.bodyBytes)) as List).cast<Map<String, dynamic>>();
      katalog = liste.map(HaritaPaketi.json).toList();
    } catch (e) {
      katalogHata = 'Paket listesi alınamadı ($e). İnternet bağlantını kontrol et.';
    }
    katalogYukleniyor = false;
    notifyListeners();
  }

  Future<void> indir(HaritaPaketi p) async {
    if (indiriliyor.containsKey(p.id)) return;
    indiriliyor[p.id] = 0;
    notifyListeners();
    final gecici = File('${_klasor.path}/${p.id}.part');
    final client = http.Client();
    try {
      final yanit = await client.send(http.Request('GET', Uri.parse(p.url)));
      if (yanit.statusCode != 200) throw 'HTTP ${yanit.statusCode}';
      final toplam = yanit.contentLength ?? p.boyut;
      var gelen = 0;
      final yaz = gecici.openWrite();
      await for (final parca in yanit.stream) {
        yaz.add(parca);
        gelen += parca.length;
        final oran = toplam > 0 ? gelen / toplam : 0.0;
        if ((oran - (indiriliyor[p.id] ?? 0)) > 0.005) {
          indiriliyor[p.id] = oran;
          notifyListeners();
        }
      }
      await yaz.close();
      final hedef = '${_klasor.path}/${p.id}.pmtiles';
      await gecici.rename(hedef);
      await _yukle(p.id, hedef);
      cevrimdisi = true;
    } catch (e) {
      if (gecici.existsSync()) gecici.deleteSync();
      katalogHata = '${p.ad} indirilemedi ($e).';
    } finally {
      client.close();
      indiriliyor.remove(p.id);
      notifyListeners();
    }
  }

  Future<void> sil(String id) async {
    saglayicilar.remove(id);
    final f = File('${_klasor.path}/$id.pmtiles');
    if (f.existsSync()) await f.delete();
    if (saglayicilar.isEmpty) cevrimdisi = false;
    notifyListeners();
  }

  void cevrimdisiAyarla(bool a) {
    cevrimdisi = a && saglayicilar.isNotEmpty;
    notifyListeners();
  }
}

class HaritalarSayfasi extends StatefulWidget {
  const HaritalarSayfasi({super.key, required this.depo});
  final HaritaDeposu depo;

  @override
  State<HaritalarSayfasi> createState() => _HaritalarSayfasiState();
}

class _HaritalarSayfasiState extends State<HaritalarSayfasi> {
  @override
  void initState() {
    super.initState();
    if (widget.depo.katalog.isEmpty) widget.depo.katalogGetir();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.depo,
      builder: (context, _) {
        final d = widget.depo;
        return Scaffold(
          appBar: AppBar(title: const Text('Çevrimdışı haritalar')),
          body: RefreshIndicator(
            onRefresh: d.katalogGetir,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                SwitchListTile(
                  value: d.cevrimdisi,
                  onChanged: d.saglayicilar.isEmpty ? null : d.cevrimdisiAyarla,
                  title: const Text('Çevrimdışı haritayı kullan', style: TextStyle(fontSize: 18)),
                  subtitle: Text(d.saglayicilar.isEmpty
                      ? 'Önce aşağıdan bir paket indir.'
                      : 'Açıkken harita internetten değil telefondaki paketlerden çizilir.'),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Paketi evde, Wi-Fi varken indir. Sonra ormanda ya da denizde çekim olmasa da harita ve konum çalışır.',
                  style: TextStyle(color: Colors.white70),
                ),
                const SizedBox(height: 16),
                if (d.katalogYukleniyor) const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator())),
                if (d.katalogHata != null)
                  Card(color: const Color(0xFF3A1E1E), child: Padding(padding: const EdgeInsets.all(12), child: Text(d.katalogHata!))),
                for (final p in d.katalog) _PaketKarti(paket: p, depo: d),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PaketKarti extends StatelessWidget {
  const _PaketKarti({required this.paket, required this.depo});
  final HaritaPaketi paket;
  final HaritaDeposu depo;

  @override
  Widget build(BuildContext context) {
    final ilerleme = depo.indiriliyor[paket.id];
    final var_ = depo.indirildi(paket.id);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(var_ ? Icons.offline_pin : Icons.map_outlined, color: var_ ? Colors.greenAccent : Colors.white70, size: 30),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(paket.ad, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                Text('${boyutYazi(paket.boyut)} · ${paket.maxzoom >= 14 ? 'sokak ayrıntısı' : 'genel görünüm'}',
                    style: const TextStyle(color: Colors.white70)),
              ]),
            ),
            if (ilerleme == null)
              var_
                  ? IconButton(
                      icon: const Icon(Icons.delete_outline),
                      tooltip: 'Sil',
                      onPressed: () => depo.sil(paket.id),
                    )
                  : FilledButton.icon(
                      onPressed: () => depo.indir(paket),
                      icon: const Icon(Icons.download),
                      label: const Text('İndir'),
                    ),
          ]),
          if (ilerleme != null) ...[
            const SizedBox(height: 10),
            LinearProgressIndicator(value: ilerleme, minHeight: 8),
            const SizedBox(height: 4),
            Text('%${(ilerleme * 100).toStringAsFixed(0)} · ${boyutYazi((paket.boyut * ilerleme).round())} / ${boyutYazi(paket.boyut)}'),
          ],
        ]),
      ),
    );
  }
}
