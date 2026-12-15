// Kiriko Rota: yer işaretleri, hedefe yönlendirme, geri dönüş, gün batımı.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart' hide Path;

import 'kayit.dart';

class Isaret {
  Isaret(this.id, this.ad, this.tur, this.konum);
  final int id;
  final String ad, tur;
  final LatLng konum;
}

const isaretTurleri = {
  'arac': ('Araç', Icons.directions_car),
  'kamp': ('Kamp', Icons.cabin),
  'balik': ('Balık', Icons.phishing),
  'su': ('Su', Icons.water_drop),
  'ev': ('Ev', Icons.home),
  'yildiz': ('Diğer', Icons.star),
};

IconData isaretIkon(String tur) => isaretTurleri[tur]?.$2 ?? Icons.place;

enum NavOlay { vardin, saptin }

/// İşaretleri ve aktif hedefi yönetir. Her konumda hedefe mesafe/yön ve rotadan sapmayı hesaplar.
class Gezgin extends ChangeNotifier {
  Gezgin(this._k);
  final Kaydedici _k;

  List<Isaret> isaretler = [];
  LatLng? hedef;
  String hedefAd = '';
  List<LatLng> takip = []; // takip edilen iz (geri dönüş)
  double? hedefMesafe; // metre
  double? hedefYon; // derece, kuzeye göre
  double? sapma; // takip izine en yakın uzaklık (metre)
  bool _vardiUyarildi = false, _sapmaUyarildi = false;

  static const sapmaSiniri = 50.0;

  Future<void> yukle() async {
    final r = await _k.isaretler();
    isaretler = r
        .map((m) => Isaret(m['id'] as int, m['ad'] as String, m['tur'] as String,
            LatLng((m['lat'] as num).toDouble(), (m['lon'] as num).toDouble())))
        .toList();
    notifyListeners();
  }

  Future<void> ekle(String ad, String tur, LatLng p) async {
    await _k.isaretEkle(ad, tur, p.latitude, p.longitude);
    await yukle();
  }

  Future<void> sil(Isaret i) async {
    await _k.isaretSil(i.id);
    if (hedef == i.konum) birak();
    await yukle();
  }

  void hedefle(LatLng p, String ad, {List<LatLng> rota = const []}) {
    hedef = p;
    hedefAd = ad;
    takip = List.of(rota);
    hedefMesafe = null;
    hedefYon = null;
    sapma = null;
    _vardiUyarildi = false;
    _sapmaUyarildi = false;
    notifyListeners();
  }

  void birak() {
    hedef = null;
    takip = [];
    hedefMesafe = null;
    sapma = null;
    notifyListeners();
  }

  /// Yeni konumda çağrılır; uyarı verilmesi gereken bir olay olduysa döner.
  NavOlay? konum(Position p) {
    final h = hedef;
    if (h == null) return null;
    NavOlay? olay;
    hedefMesafe = Geolocator.distanceBetween(p.latitude, p.longitude, h.latitude, h.longitude);
    hedefYon = (Geolocator.bearingBetween(p.latitude, p.longitude, h.latitude, h.longitude) + 360) % 360;
    if (hedefMesafe! < 15 && !_vardiUyarildi) {
      _vardiUyarildi = true;
      olay = NavOlay.vardin;
    }
    if (takip.length >= 2) {
      var enAz = double.infinity;
      for (final t in takip) {
        final d = Geolocator.distanceBetween(p.latitude, p.longitude, t.latitude, t.longitude);
        if (d < enAz) enAz = d;
      }
      sapma = enAz;
      if (enAz > sapmaSiniri && !_sapmaUyarildi && p.accuracy < 30) {
        _sapmaUyarildi = true;
        olay ??= NavOlay.saptin;
      } else if (enAz < sapmaSiniri * 0.6) {
        _sapmaUyarildi = false; // rotaya dönünce bir sonraki sapmada yine uyar
      }
    }
    notifyListeners();
    return olay;
  }
}

/// Üstte duran hedef kartı: telefonun baktığı yöne göre dönen ok + kalan mesafe.
class HedefKarti extends StatelessWidget {
  const HedefKarti({super.key, required this.gezgin, required this.bakis, required this.kapat});
  final Gezgin gezgin;
  final double? bakis; // pusula yönü
  final VoidCallback kapat;

  @override
  Widget build(BuildContext context) {
    final g = gezgin;
    final m = g.hedefMesafe;
    final aci = (g.hedefYon != null && bakis != null) ? (g.hedefYon! - bakis!) * math.pi / 180 : null;
    final sapti = (g.sapma ?? 0) > Gezgin.sapmaSiniri;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
      decoration: BoxDecoration(
        color: const Color(0xF0101214),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: sapti ? Colors.redAccent : Colors.greenAccent, width: 2),
      ),
      child: Row(children: [
        SizedBox(
          width: 56,
          height: 56,
          child: aci == null
              ? const Icon(Icons.explore, size: 40, color: Colors.white54)
              : Transform.rotate(angle: aci, child: const Icon(Icons.navigation, size: 52, color: Colors.greenAccent)),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(g.hedefAd, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, color: Colors.white70)),
            Text(m == null ? 'Konum bekleniyor…' : mesafeYazi(m), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700)),
            if (sapti)
              Text('Rotadan ${g.sapma!.toStringAsFixed(0)} m uzaktasın', style: const TextStyle(color: Colors.redAccent, fontWeight: FontWeight.w600))
            else if (aci == null && g.hedefYon != null)
              Text('Yön: ${g.hedefYon!.toStringAsFixed(0)}° (pusula yok)', style: const TextStyle(color: Colors.white54)),
          ]),
        ),
        IconButton(icon: const Icon(Icons.close), tooltip: 'Yönlendirmeyi bitir', onPressed: kapat),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// Güneş doğuşu / batışı (internetsiz; NOAA gündoğumu denklemi, ~1 dk hassasiyet)

double _rad(double d) => d * math.pi / 180;
double _der(double r) => r * 180 / math.pi;

/// Verilen günün gün doğumu ve batımı (yerel saat). Kutup gecesi/gündüzünde null.
(DateTime, DateTime)? gunesSaatleri(DateTime gun, double lat, double lon) {
  final ogle = DateTime.utc(gun.year, gun.month, gun.day, 12);
  final jd = ogle.millisecondsSinceEpoch / 86400000 + 2440587.5;
  final n = (jd - 2451545.0 + 0.0008).roundToDouble();
  final jYildiz = n - lon / 360;
  final m = (357.5291 + 0.98560028 * jYildiz) % 360;
  final c = 1.9148 * math.sin(_rad(m)) + 0.02 * math.sin(_rad(2 * m)) + 0.0003 * math.sin(_rad(3 * m));
  final lambda = (m + c + 180 + 102.9372) % 360;
  final jGecis = 2451545.0 + jYildiz + 0.0053 * math.sin(_rad(m)) - 0.0069 * math.sin(_rad(2 * lambda));
  final sinD = math.sin(_rad(lambda)) * math.sin(_rad(23.4397));
  final cosD = math.cos(math.asin(sinD));
  final cosW = (math.sin(_rad(-0.833)) - math.sin(_rad(lat)) * sinD) / (math.cos(_rad(lat)) * cosD);
  if (cosW < -1 || cosW > 1) return null;
  final w = _der(math.acos(cosW));
  DateTime tarih(double j) => DateTime.fromMillisecondsSinceEpoch(((j - 2440587.5) * 86400000).round(), isUtc: true).toLocal();
  return (tarih(jGecis - w / 360), tarih(jGecis + w / 360));
}

String _hm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

String _kalan(Duration d) {
  final s = d.inHours, dk = d.inMinutes % 60;
  return s > 0 ? '$s sa $dk dk' : '$dk dk';
}

/// "Gün batımı 16:42 · 1 sa 10 dk" çipi; az kalınca turuncu, çok az kalınca kırmızı.
class GunesCipi extends StatelessWidget {
  const GunesCipi({super.key, required this.lat, required this.lon});
  final double lat, lon;

  @override
  Widget build(BuildContext context) {
    final simdi = DateTime.now();
    final bugun = gunesSaatleri(simdi, lat, lon);
    if (bugun == null) return const SizedBox.shrink();
    final (dogus, batis) = bugun;
    String metin;
    Color renk = Colors.white;
    IconData ikon;
    if (simdi.isBefore(dogus)) {
      ikon = Icons.wb_twilight;
      metin = 'Gün doğumu ${_hm(dogus)} · ${_kalan(dogus.difference(simdi))} sonra';
    } else if (simdi.isBefore(batis)) {
      final kalan = batis.difference(simdi);
      ikon = Icons.wb_sunny;
      metin = 'Gün batımı ${_hm(batis)} · ${_kalan(kalan)} kaldı';
      if (kalan.inMinutes < 30) {
        renk = Colors.redAccent;
      } else if (kalan.inMinutes < 60) {
        renk = const Color(0xFFFF7A1A);
      }
    } else {
      final yarin = gunesSaatleri(simdi.add(const Duration(days: 1)), lat, lon);
      ikon = Icons.nightlight_round;
      metin = yarin == null ? 'Hava karanlık' : 'Hava karanlık · gün doğumu ${_hm(yarin.$1)}';
      renk = Colors.lightBlueAccent;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(color: const Color(0xE6101214), borderRadius: BorderRadius.circular(20)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(ikon, size: 18, color: renk),
        const SizedBox(width: 8),
        Text(metin, style: TextStyle(fontSize: 14, color: renk, fontWeight: FontWeight.w600)),
      ]),
    );
  }
}
