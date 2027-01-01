#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="build/DerivedData/Build/Products/Debug-iphonesimulator/BeautyRepo.app"
id=com.seventhwell.BeautyRepo
mkdir -p build/screens
phase=${1:-all}

if [[ $phase == boot || $phase == all ]]; then
  xcrun simctl list devices available -j > build/devices.json
  python3 - <<'PY' > build/phone
import json
phones=[d for runtime,devices in sorted(json.load(open('build/devices.json'))['devices'].items(),reverse=True)
        if 'iOS-26-' in runtime for d in devices if d['name'].startswith('iPhone')]
if not phones:
    raise SystemExit('Install an iOS 26 iPhone simulator runtime first.')
print(next((p for p in phones if p['name'] in ['iPhone 17 Pro','iPhone 16 Pro']), phones[0])['udid'])
PY
  xcrun simctl boot "$(cat build/phone)" || xcrun simctl bootstatus "$(cat build/phone)"
fi
phone=$(cat build/phone)

if [[ $phase == install || $phase == all ]]; then
  test -f "$app/BeautyRepo"
  # Inspect both the resource tree and directly linked frameworks.
  if [[ -n "$(find "$app" -type f \( -iname '*.html' -o -iname '*.js' -o -iname '*.css' -o -iname '*.wasm' \) -print)" ]]; then exit 1; fi
  otool -L "$app/BeautyRepo" > build/dependencies.txt
  if [[ -f "$app/BeautyRepo.debug.dylib" ]]; then otool -L "$app/BeautyRepo.debug.dylib" >> build/dependencies.txt; fi
  if grep -E 'WebKit.framework|JavaScriptCore.framework' build/dependencies.txt; then exit 1; fi
  xcrun simctl bootstatus "$phone" -b
  xcrun simctl install "$phone" "$app"
fi

if [[ $phase == check || $phase == all ]]; then
  root=$(xcrun simctl get_app_container "$phone" "$id" data)
  rm -f "$root/Documents/check.txt" "$root/Documents/edited.jpg"
  xcrun simctl launch --terminate-running-process "$phone" "$id" -NativeTest diagnostics -AppleLanguages '(ja)' -AppleLocale ja_JP
  for i in {1..100}; do
    if grep -Eiq '^OK:|^failed|fail(ure|ed)$' "$root/Documents/check.txt" 2>/dev/null; then break; fi
    sleep 2
  done
  cp "$root/Documents/check.txt" build/screens/
  cat build/screens/check.txt
  if [[ -f "$root/Documents/edited.jpg" ]]; then cp "$root/Documents/edited.jpg" build/screens/; fi
  grep -q '^OK:' build/screens/check.txt
  test -s build/screens/edited.jpg
fi

if [[ $phase == screens || $phase == all ]]; then
  xcrun simctl status_bar "$phone" override --time 9:41 --batteryState charged --batteryLevel 100 || true
  for view in start home shelf report album swatch studio; do
    demo=YES
    if [[ "$view" == start ]]; then demo=NO; fi
    echo "Rendering $view"
    xcrun simctl launch --terminate-running-process "$phone" "$id" -NativeTest "$view" -beauty.demo "$demo" -AppleLanguages '(ja)' -AppleLocale ja_JP
    sleep 5
    xcrun simctl io "$phone" screenshot "build/screens/$view.png"
  done
fi
