#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="build/DerivedData/Build/Products/Debug-iphonesimulator/BeautyRepo.app"
test -f "$app/BeautyRepo"
# Guard the compiled application as well as its sources.
if find "$app" -iregex '.*\.\(html\|js\|css\|wasm\)$' | grep -q .; then exit 1; fi
otool -L "$app/BeautyRepo" > build/dependencies.txt
if [[ -f "$app/BeautyRepo.debug.dylib" ]]; then otool -L "$app/BeautyRepo.debug.dylib" >> build/dependencies.txt; fi
if grep -E 'WebKit.framework|JavaScriptCore.framework' build/dependencies.txt; then exit 1; fi
mkdir -p build/screens
xcrun simctl list devices available -j > build/devices.json
phone=$(python3 - <<'PY'
import json
phones=[d for runtime,devices in sorted(json.load(open('build/devices.json'))['devices'].items(),reverse=True)
        if 'iOS-' in runtime for d in devices if d['name'].startswith('iPhone')]
print(next((p for p in phones if p['name'] in ['iPhone 17 Pro','iPhone 16 Pro']), phones[0])['udid'])
PY
)
xcrun simctl boot "$phone" || xcrun simctl bootstatus "$phone"
xcrun simctl bootstatus "$phone" -b
xcrun simctl install "$phone" "$app"
id=com.seventhwell.BeautyRepo
root=$(xcrun simctl get_app_container "$phone" "$id" data)
xcrun simctl status_bar "$phone" override --time 9:41 --batteryState charged --batteryLevel 100 || true
for view in home shelf report album swatch studio; do
  xcrun simctl launch --terminate-running-process "$phone" "$id" -NativeTest "$view" -beauty.demo YES -AppleLanguages '(ja)' -AppleLocale ja_JP
  sleep 4
  xcrun simctl io "$phone" screenshot "build/screens/$view.png"
done
xcrun simctl launch --terminate-running-process "$phone" "$id" -NativeTest diagnostics -AppleLanguages '(ja)' -AppleLocale ja_JP
for i in {1..60}; do
  if grep -q '^OK:' "$root/Documents/check.txt" 2>/dev/null; then break; fi
  sleep 2
done
cp "$root/Documents/check.txt" build/screens/
cp "$root/Documents/edited.jpg" build/screens/
cat build/screens/check.txt
grep -q '^OK:' build/screens/check.txt
