#!/usr/bin/env bash
# flutter create ile üretilen android/ ve ios/ klasörlerine izinleri ve uygulama adını ekler.
set -euo pipefail

if [ -f android/app/src/main/AndroidManifest.xml ]; then
  M=android/app/src/main/AndroidManifest.xml
  if ! grep -q ACCESS_FINE_LOCATION "$M"; then
    sed -i.bak 's#<manifest xmlns:android="http://schemas.android.com/apk/res/android">#&\
    <uses-permission android:name="android.permission.INTERNET"/>\
    <uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>\
    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>\
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>\
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_LOCATION"/>\
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>\
    <uses-permission android:name="android.permission.WAKE_LOCK"/>\
    <uses-permission android:name="android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS"/>#' "$M"
    NIYET='        <intent><action android:name="android.intent.action.SENDTO"/><data android:scheme="smsto"/></intent>\
        <intent><action android:name="android.intent.action.VIEW"/><data android:scheme="sms"/></intent>\
        <intent><action android:name="android.intent.action.VIEW"/><data android:scheme="https"/></intent>'
    if grep -q "</queries>" "$M"; then
      sed -i.bak "0,/<\/queries>/s##$NIYET\\
    </queries>#" "$M"
    else
      sed -i.bak "s#</manifest>#    <queries>\\
$NIYET\\
    </queries>\\
</manifest>#" "$M"
    fi
  fi
  sed -i.bak 's#android:label="[^"]*"#android:label="Kiriko Rota"#' "$M"
  rm -f "$M.bak"
  echo "Android manifest hazır"
fi

if [ -f ios/Runner/Info.plist ] && [ -x /usr/libexec/PlistBuddy ]; then
  P=ios/Runner/Info.plist
  PB=/usr/libexec/PlistBuddy
  $PB -c "Delete :NSLocationWhenInUseUsageDescription" "$P" 2>/dev/null || true
  $PB -c "Add :NSLocationWhenInUseUsageDescription string Kiriko Rota konumunu haritada göstermek için kullanır." "$P"
  $PB -c "Delete :NSLocationAlwaysAndWhenInUseUsageDescription" "$P" 2>/dev/null || true
  $PB -c "Add :NSLocationAlwaysAndWhenInUseUsageDescription string Kayıt sırasında rotanı ekran kapalıyken de kaydetmek için kullanılır." "$P"
  $PB -c "Delete :UIBackgroundModes" "$P" 2>/dev/null || true
  $PB -c "Add :UIBackgroundModes array" "$P"
  $PB -c "Add :UIBackgroundModes:0 string location" "$P"
  $PB -c "Set :CFBundleDisplayName Kiriko Rota" "$P" 2>/dev/null || $PB -c "Add :CFBundleDisplayName string Kiriko Rota" "$P"
  echo "iOS Info.plist hazır"
fi
