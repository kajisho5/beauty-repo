#!/bin/bash
# Works with the Bash 3.2 shipped on macOS. Never trace signing arguments.
set +x
set -euo pipefail
umask 077

fail() { printf '%s\n' "$*" >&2; exit 1; }
usage() {
  cat <<'HELP'
Beauty Repo のビルド手順（Xcode 26 以降）
  bash scripts/testflight.sh             シミュレータ向けに署名なしでビルド
  bash scripts/testflight.sh archive     署名した実機用アーカイブを作成
  bash scripts/testflight.sh upload      アーカイブを作成し、App Store Connect に送信

archive と upload には TEAM_ID と BUNDLE_ID を指定してください。
BUILD_NUMBER を省略すると Xcode プロジェクトのビルド番号を使います。
送信済みの番号は使えません。新しい番号を選んでください。
署名には Xcode のアカウントを使います。チームの API キーを使う場合は
ASC_KEY_PATH（.p8 ファイルのパス）、ASC_KEY_ID、ASC_ISSUER_ID を指定します。
HELP
}

mode=${1:-smoke}
[[ $# -le 1 ]] || { usage >&2; exit 2; }
case "$mode" in
  smoke|archive|upload) ;;
  -h|--help|help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac

signing=(-allowProvisioningUpdates)
if [[ "$mode" != smoke ]]; then
  [[ ${TEAM_ID:-} =~ ^[A-Z0-9]{10}$ ]] || fail 'Apple Developer の10文字の TEAM_ID を指定してください。'
  [[ ${BUNDLE_ID:-} =~ ^[a-zA-Z0-9-]+([.][a-zA-Z0-9-]+)*$ ]] ||
    fail 'App Store Connect に登録した BUNDLE_ID を指定してください。'
  if [[ -n "${BUILD_NUMBER:-}" ]]; then
    [[ "$BUILD_NUMBER" =~ ^[0-9]+([.][0-9]+){0,2}$ ]] ||
      fail 'BUILD_NUMBER は数字とピリオドで1〜3個の整数を指定してください。'
  fi
  if [[ -n "${ASC_KEY_PATH:-}${ASC_KEY_ID:-}${ASC_ISSUER_ID:-}" ]]; then
    [[ -n "${ASC_KEY_PATH:-}" && -n "${ASC_KEY_ID:-}" && -n "${ASC_ISSUER_ID:-}" ]] ||
      fail 'API キーを使う場合は ASC_KEY_PATH、ASC_KEY_ID、ASC_ISSUER_ID の3つを指定してください。'
    [[ -f "$ASC_KEY_PATH" && -r "$ASC_KEY_PATH" ]] || fail 'API キーのファイルが読めません。'
    key="$ASC_KEY_PATH"
    [[ "$key" == /* ]] || key="$PWD/$key"
    signing+=(-authenticationKeyPath "$key" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
  fi
fi

cd "$(dirname "${BASH_SOURCE[0]}")/.."
command -v python3 >/dev/null || fail 'Python 3 をインストールしてください。'
python3 scripts/preflight.py
command -v xcodebuild >/dev/null && command -v xcrun >/dev/null ||
  fail 'Mac で Xcode 26 以降を起動し、コマンドラインツールを選択してください。'
version="$(xcodebuild -version)"
[[ "$version" =~ ^Xcode[[:space:]]([0-9]+) ]] && (( BASH_REMATCH[1] >= 26 )) ||
  fail 'Xcode 26 以降を選択してください。'
sdk=iphoneos
if [[ "$mode" == smoke ]]; then sdk=iphonesimulator; fi
sdk_version="$(xcrun --sdk "$sdk" --show-sdk-version)"
[[ "$sdk_version" =~ ^([0-9]+) ]] && (( BASH_REMATCH[1] >= 26 )) ||
  fail 'iOS 26 以降の SDK をインストールしてください。'

project=(-project BeautyRepo.xcodeproj -scheme BeautyRepo)
if [[ "$mode" == smoke ]]; then
  xcodebuild "${project[@]}" -configuration Debug -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=NO build
  printf '%s\n' 'シミュレータ向けビルドが完了しました。'
  exit 0
fi

# Keep every successful archive if a later export fails. A retry cannot reuse
# an archive belonging to an earlier build or to another Apple team.
mkdir -p "$PWD/build"
work="$(mktemp -d "$PWD/build/BeautyRepo.XXXXXXXX")"
archive="$work/BeautyRepo.xcarchive"
overrides=(CODE_SIGN_STYLE=Automatic "DEVELOPMENT_TEAM=$TEAM_ID" "PRODUCT_BUNDLE_IDENTIFIER=$BUNDLE_ID")
if [[ -n "${BUILD_NUMBER:-}" ]]; then overrides+=("CURRENT_PROJECT_VERSION=$BUILD_NUMBER"); fi

xcodebuild -quiet "${project[@]}" -configuration Release -destination 'generic/platform=iOS' \
  -archivePath "$archive" "${signing[@]}" "${overrides[@]}" archive
app="$archive/Products/Applications/BeautyRepo.app"
codesign --verify --strict "$app"
python3 - "$app" "$BUNDLE_ID" "${BUILD_NUMBER:-}" <<'PY'
import pathlib, plistlib, sys
app = pathlib.Path(sys.argv[1])
with (app / "Info.plist").open("rb") as f:
    info = plistlib.load(f)
if info.get("CFBundleIdentifier") != sys.argv[2]:
    sys.exit("署名対象の Bundle ID が指定値と一致しません。")
version = info.get("CFBundleShortVersionString")
build = info.get("CFBundleVersion")
if not (version and build) or (sys.argv[3] and build != sys.argv[3]):
    sys.exit("アーカイブのバージョンとビルド番号を確認してください。")
for filename in ("Assets.car", "PrivacyInfo.xcprivacy", "hero.webp"):
    if not (app / filename).is_file():
        sys.exit("アーカイブに " + filename + " が含まれていません。")
print(f"Beauty Repo {version}（ビルド {build}）の署名と同梱ファイルを確認しました。")
PY
printf '%s\n' "$archive"
if [[ "$mode" == upload ]]; then
  xcodebuild -exportArchive -quiet -archivePath "$archive" -exportPath "$work/export" \
    -exportOptionsPlist "$PWD/ExportOptions.plist" "${signing[@]}"
  printf '%s\n' 'App Store Connect に送信しました。処理状況を TestFlight で確認してください。'
fi
