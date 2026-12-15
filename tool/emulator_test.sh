#!/usr/bin/env bash
# Emülatörde uygulamayı açıp iki ekran görüntüsü alır: internet haritası ve çevrimdışı paket.
set -x
PKG=com.kiriko.rota
APK=build/app/outputs/flutter-apk/app-debug.apk
mkdir -p ekran

adb install -r "$APK"
adb shell pm grant $PKG android.permission.ACCESS_FINE_LOCATION
adb shell pm grant $PKG android.permission.ACCESS_COARSE_LOCATION
adb emu geo fix 28.9784 41.0082   # İstanbul (boylam enlem)

# 1) İnternet haritası
adb shell monkey -p $PKG -c android.intent.category.LAUNCHER 1
sleep 25
adb emu geo fix 28.9785 41.0083
sleep 10
adb exec-out screencap -p > ekran/1-internet.png

# 2) Çevrimdışı paket: dosyayı uygulamanın klasörüne koy, yeniden aç
adb shell am force-stop $PKG
adb push turkiye-genel.pmtiles /data/local/tmp/turkiye-genel.pmtiles
adb shell run-as $PKG mkdir -p app_flutter/haritalar
adb shell run-as $PKG cp /data/local/tmp/turkiye-genel.pmtiles app_flutter/haritalar/turkiye-genel.pmtiles
adb shell monkey -p $PKG -c android.intent.category.LAUNCHER 1
sleep 30
adb emu geo fix 28.9784 41.0082
sleep 10
adb exec-out screencap -p > ekran/2-cevrimdisi.png

adb logcat -d -s flutter > ekran/flutter-log.txt || true
ls -la ekran
exit 0
