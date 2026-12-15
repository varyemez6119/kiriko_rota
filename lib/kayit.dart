// Kiriko Rota - Aşama 3: rota kaydı ve veritabanı.
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:path/path.dart' as yol;
import 'package:sqflite/sqflite.dart';

class Gezi {
  Gezi(this.m);
  final Map<String, Object?> m;
  int get id => m['id'] as int;
  DateTime get baslangic => DateTime.fromMillisecondsSinceEpoch(m['baslangic'] as int);
  DateTime? get bitis => m['bitis'] == null ? null : DateTime.fromMillisecondsSinceEpoch(m['bitis'] as int);
  String get mod => m['mod'] as String;
  double get mesafe => (m['mesafe'] as num?)?.toDouble() ?? 0; // metre
  Duration get sure => Duration(seconds: (m['sure'] as int?) ?? 0);
  double get maxHiz => (m['maxhiz'] as num?)?.toDouble() ?? 0; // m/s
  double get tirmanis => (m['tirmanis'] as num?)?.toDouble() ?? 0; // metre
  /// Hareket halindeki ortalama hız (m/s)
  double get ortHiz => sure.inSeconds > 0 ? mesafe / sure.inSeconds : 0;
}

class Nokta {
  Nokta(this.t, this.lat, this.lon, this.alt, this.hiz);
  final DateTime t;
  final double lat, lon, alt, hiz;
  LatLng get konum => LatLng(lat, lon);
}

/// Kayıt motoru: gelen konumları süzer, veritabanına yazar, canlı istatistik tutar.
class Kaydedici extends ChangeNotifier {
  Database? _db;

  int? aktifGezi;
  String _mod = 'orman';
  final List<LatLng> iz = [];
  double mesafe = 0;
  double maxHiz = 0;
  double tirmanis = 0;
  DateTime? baslangic;
  Position? _son;
  double? _altRef;

  bool get kayitta => aktifGezi != null;
  Duration get gecen => baslangic == null ? Duration.zero : DateTime.now().difference(baslangic!);

  Future<void> ac() async {
    final klasor = await getDatabasesPath();
    _db = await openDatabase(
      yol.join(klasor, 'kiriko_rota.db'),
      version: 2,
      onUpgrade: (db, eski, yeni) async {
        if (eski < 2) await _isaretTablosu(db);
      },
      onCreate: (db, _) async {
        await _isaretTablosu(db);
        await db.execute('CREATE TABLE geziler(id INTEGER PRIMARY KEY AUTOINCREMENT, baslangic INTEGER NOT NULL, '
            'bitis INTEGER, mod TEXT NOT NULL, mesafe REAL DEFAULT 0, sure INTEGER DEFAULT 0, maxhiz REAL DEFAULT 0, tirmanis REAL DEFAULT 0)');
        await db.execute('CREATE TABLE noktalar(gezi_id INTEGER NOT NULL, t INTEGER NOT NULL, lat REAL NOT NULL, lon REAL NOT NULL, '
            'alt REAL, hiz REAL, dogruluk REAL)');
        await db.execute('CREATE INDEX noktalar_gezi ON noktalar(gezi_id, t)');
      },
    );
    // Uygulama kayıt sırasında kapandıysa yarım kalan geziyi son noktasında kapat
    final yarim = await _db!.query('geziler', where: 'bitis IS NULL');
    for (final g in yarim) {
      final son = await _db!.rawQuery('SELECT MAX(t) AS t FROM noktalar WHERE gezi_id = ?', [g['id']]);
      final t = son.first['t'] as int?;
      if (t == null) {
        await _db!.delete('geziler', where: 'id = ?', whereArgs: [g['id']]);
      } else {
        await _db!.update('geziler', {'bitis': t, 'sure': (t - (g['baslangic'] as int)) ~/ 1000},
            where: 'id = ?', whereArgs: [g['id']]);
      }
    }
  }

  static Future<void> _isaretTablosu(Database db) => db.execute(
      'CREATE TABLE IF NOT EXISTS isaretler(id INTEGER PRIMARY KEY AUTOINCREMENT, ad TEXT NOT NULL, tur TEXT NOT NULL, '
      'lat REAL NOT NULL, lon REAL NOT NULL, zaman INTEGER NOT NULL)');

  Future<List<Map<String, Object?>>> isaretler() async => _db == null ? [] : _db!.query('isaretler', orderBy: 'zaman DESC');

  Future<int> isaretEkle(String ad, String tur, double lat, double lon) => _db!.insert('isaretler',
      {'ad': ad, 'tur': tur, 'lat': lat, 'lon': lon, 'zaman': DateTime.now().millisecondsSinceEpoch});

  Future<void> isaretSil(int id) async => _db?.delete('isaretler', where: 'id = ?', whereArgs: [id]);

  Future<void> baslat(String mod) async {
    if (kayitta || _db == null) return;
    _mod = mod;
    baslangic = DateTime.now();
    aktifGezi = await _db!.insert('geziler', {'baslangic': baslangic!.millisecondsSinceEpoch, 'mod': _mod});
    iz.clear();
    mesafe = 0;
    maxHiz = 0;
    tirmanis = 0;
    _son = null;
    _altRef = null;
    notifyListeners();
  }

  /// Her konum güncellemesinde çağrılır. Kötü ve duruş noktaları atılır.
  void nokta(Position p) {
    final id = aktifGezi;
    if (id == null || _db == null) return;
    if (p.accuracy > 25) return; // bina arası / zayıf sinyal sıçramaları
    final hiz = p.speed < 0 ? 0.0 : p.speed;
    final son = _son;
    if (son != null) {
      final d = Geolocator.distanceBetween(son.latitude, son.longitude, p.latitude, p.longitude);
      // Dururken GPS yerinde titrer: hem yakın hem yavaşsa noktayı ekleme
      if (d < 3 || (d < 8 && hiz < 0.5)) return;
      // Fiziksel olarak imkânsız sıçrama (> 300 km/s) -> at
      final dt = p.timestamp.difference(son.timestamp).inMilliseconds / 1000;
      if (dt > 0 && d / dt > 83) return;
      mesafe += d;
    }
    if (hiz > maxHiz) maxHiz = hiz;
    // Tırmanış: GPS yüksekliği gürültülü; ancak 3 m'den büyük değişimler sayılır
    if (_altRef == null) {
      _altRef = p.altitude;
    } else if ((p.altitude - _altRef!).abs() >= 3) {
      if (p.altitude > _altRef!) tirmanis += p.altitude - _altRef!;
      _altRef = p.altitude;
    }
    _son = p;
    iz.add(LatLng(p.latitude, p.longitude));
    _db!.insert('noktalar', {
      'gezi_id': id,
      't': p.timestamp.millisecondsSinceEpoch,
      'lat': p.latitude,
      'lon': p.longitude,
      'alt': p.altitude,
      'hiz': hiz,
      'dogruluk': p.accuracy,
    });
    notifyListeners();
  }

  /// Kaydı bitirir. Çok kısa kayıtlar (< 20 m) silinir. Kaydedilen gezinin id'sini döner.
  Future<int?> bitir() async {
    final id = aktifGezi;
    if (id == null || _db == null) return null;
    aktifGezi = null;
    final b = baslangic!;
    baslangic = null;
    int? sonuc;
    if (mesafe < 20 || iz.length < 2) {
      await _db!.delete('noktalar', where: 'gezi_id = ?', whereArgs: [id]);
      await _db!.delete('geziler', where: 'id = ?', whereArgs: [id]);
    } else {
      final simdi = DateTime.now();
      await _db!.update(
        'geziler',
        {
          'bitis': simdi.millisecondsSinceEpoch,
          'sure': simdi.difference(b).inSeconds,
          'mesafe': mesafe,
          'maxhiz': maxHiz,
          'tirmanis': tirmanis,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      sonuc = id;
    }
    iz.clear();
    notifyListeners();
    return sonuc;
  }

  Future<List<Gezi>> geziler() async {
    if (_db == null) return [];
    final r = await _db!.query('geziler', where: 'bitis IS NOT NULL', orderBy: 'baslangic DESC');
    return r.map(Gezi.new).toList();
  }

  Future<List<Nokta>> noktalar(int geziId) async {
    if (_db == null) return [];
    final r = await _db!.query('noktalar', where: 'gezi_id = ?', whereArgs: [geziId], orderBy: 't');
    return r
        .map((m) => Nokta(
              DateTime.fromMillisecondsSinceEpoch(m['t'] as int),
              (m['lat'] as num).toDouble(),
              (m['lon'] as num).toDouble(),
              (m['alt'] as num?)?.toDouble() ?? 0,
              (m['hiz'] as num?)?.toDouble() ?? 0,
            ))
        .toList();
  }

  Future<void> sil(int geziId) async {
    await _db?.delete('noktalar', where: 'gezi_id = ?', whereArgs: [geziId]);
    await _db?.delete('geziler', where: 'id = ?', whereArgs: [geziId]);
    notifyListeners();
  }
}

/// Mesafe ve süre yazıları (deniz modunda deniz mili).
String mesafeYazi(double m, {bool deniz = false}) {
  if (deniz) return '${(m / 1852).toStringAsFixed(2)} nm';
  if (m < 1000) return '${m.toStringAsFixed(0)} m';
  return '${(m / 1000).toStringAsFixed(m < 10000 ? 2 : 1)} km';
}

String sureYazi(Duration d) {
  final s = d.inHours, dk = d.inMinutes % 60, sn = d.inSeconds % 60;
  return s > 0 ? '$s:${dk.toString().padLeft(2, '0')}:${sn.toString().padLeft(2, '0')}' : '$dk:${sn.toString().padLeft(2, '0')}';
}
