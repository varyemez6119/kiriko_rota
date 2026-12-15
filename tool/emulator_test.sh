#!/usr/bin/env bash
# Emülatörde uygulamayı açıp iki ekran görüntüsü alır: internet haritası ve çevrimdışı paket.
set -x
PKG=com.kiriko.kiriko_rota
APK=build/app/outputs/flutter-apk/app-debug.apk
mkdir -p ekran

adb install -r "$APK"
adb shell pm grant $PKG android.permission.ACCESS_FINE_LOCATION
adb shell pm grant $PKG android.permission.ACCESS_COARSE_LOCATION
adb emu geo fix 28.9784 41.0082   # İstanbul (boylam enlem)

# 1) İnternet haritası
adb shell am start -W -n $PKG/.MainActivity
sleep 25
adb emu geo fix 28.9785 41.0083
sleep 10
adb exec-out screencap -p > ekran/1-internet.png

# 2) Çevrimdışı paket: dosyayı uygulamanın klasörüne koy, yeniden aç
adb shell am force-stop $PKG
adb push turkiye-tam.pmtiles /data/local/tmp/turkiye-tam.pmtiles
adb shell run-as $PKG mkdir -p app_flutter/haritalar
adb shell run-as $PKG cp /data/local/tmp/turkiye-tam.pmtiles app_flutter/haritalar/turkiye-tam.pmtiles
adb shell am start -W -n $PKG/.MainActivity
sleep 30
adb emu geo fix 28.9784 41.0082
sleep 10
adb exec-out screencap -p > ekran/2-cevrimdisi.png

# 2b) Yakınlaştır: çift dokunuş = 1 zoom (16 -> 17 -> 18 -> 19)
for z in 17 18 19; do
  adb shell input tap 540 1000; sleep 0.15; adb shell input tap 540 1000
  sleep 12
  adb exec-out screencap -p > ekran/4-zoom$z.png
done

# 3) Yatay ekran
adb shell settings put system accelerometer_rotation 0
adb shell settings put system user_rotation 1
sleep 12
adb exec-out screencap -p > ekran/3-yatay.png
adb shell settings put system user_rotation 0

{ echo '--- etkin ekran'; adb shell dumpsys activity activities | grep -i resumed; echo '--- log'; adb logcat -d | grep -i -E 'flutter|AndroidRuntime|kiriko' | tail -300; } > ekran/log.txt 2>&1 || true
ls -la ekran
exit 0
