// Kiriko Rota: çevrimdışı harita teması (Protomaps v4 açık tema, isimler düzeltilmiş).
//
// Protomaps'ın kendi temasındaki isim (text-field) kuralları "is-supported-script", "format" gibi
// ifadeler kullanıyor; Flutter tarafındaki çizici bunları tanımadığı için hiçbir isim çizilmiyordu.
// Burada temayı kopyalayıp her isim kuralını basit "Türkçe ad varsa o, yoksa ad" kuralıyla değiştiriyoruz.
import 'dart:convert';

// ignore: implementation_imports
import 'package:vector_map_tiles_pmtiles/src/themes/v4/_package.dart' as v4;
import 'package:vector_tile_renderer/vector_tile_renderer.dart';

Theme? _tema;

Theme kirikoTemasi() => _tema ??= _kur();

Theme _kur() {
  final katmanlar = (jsonDecode(jsonEncode(v4.themeLight)) as List).cast<Map<String, dynamic>>();
  for (final k in katmanlar) {
    final yerlesim = k['layout'];
    if (yerlesim is Map && yerlesim.containsKey('text-field')) {
      yerlesim['text-field'] = [
        'coalesce',
        ['get', 'name:tr'],
        ['get', 'name'],
        ['get', 'pgf:name'],
      ];
      // Yazı tipi telefondaki varsayılan yazı tipine düşer; Türkçe karakterler sorunsuz çizilir.
    }
  }
  return ThemeReader().read({
    'version': 8,
    'sources': {
      'protomaps': {'type': 'vector', 'url': 'https://example.com/tiles.json'},
    },
    'layers': katmanlar,
  });
}
