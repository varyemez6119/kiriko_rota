# Kiriko Rota

Ormanda, denizde ve şehirde konumu, rotayı ve geçmiş gezileri gösteren iOS + Android uygulaması (Flutter).

## Aşama 1 (bu sürüm)
- Harita, canlı konum, doğruluk dairesi, baktığın yönü gösteren koni
- Mod seçici: Orman (topografik), Deniz (OpenSeaMap işaretleri, knot), Şehir (sokak)
- Hız, yükseklik, yön, doğruluk; dokununca koordinat kopyalanır

## Derleme
`main` dalına her gönderimde GitHub Actions iki dosya üretir (Actions sekmesi → son çalıştırma → Artifacts):
- **KirikoRota-android** → `app-release.apk`, Samsung'a doğrudan kurulur
- **KirikoRota-ios** → `KirikoRota.ipa`, imzasızdır; PlumeImpactor ile Apple ID'nle imzalanıp iPhone'a kurulur

`android/` ve `ios/` klasörleri derlemede `flutter create` ile üretilir, izinleri `tool/platform_setup.sh` ekler.

## Her zaman son sürüm (giriş gerekmez)
- Android: https://github.com/varyemez6119/kiriko_rota/releases/latest/download/KirikoRota.apk
- iOS: https://github.com/varyemez6119/kiriko_rota/releases/latest/download/KirikoRota.ipa
