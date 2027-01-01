#!/usr/bin/env python3
"""Static packaging checks. Uses only the Python standard library, no signing."""
import json
import os
import plistlib
import re
import struct
import sys
import zlib
from pathlib import Path
from xml.etree import ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "BeautyRepo"
PROJ = ROOT / "BeautyRepo.xcodeproj"


def check(ok, message):
    if not ok:
        raise ValueError(message)


def plist(path):
    with path.open("rb") as source:
        return plistlib.load(source)


def check_icon():
    folder = APP / "Assets.xcassets" / "AppIcon.appiconset"
    doc = json.loads((folder / "Contents.json").read_text(encoding="utf-8"))
    image = next((img for img in doc["images"]
                  if img.get("size") == "1024x1024" and img.get("platform") == "ios"
                  and not img.get("appearances")), None)
    check(image and image.get("filename"), "1024px の AppIcon が見つかりません。")
    raw = (folder / image["filename"]).read_bytes()
    check(raw.startswith(b"\x89PNG\r\n\x1a\n"), "AppIcon は PNG を使用してください。")
    p, end = 8, False
    while p < len(raw):
        length = int.from_bytes(raw[p:p+4], "big")
        kind = raw[p+4:p+8]
        data = raw[p+8:p+8+length]
        crc = raw[p+8+length:p+12+length]
        check(zlib.crc32(kind+data) == int.from_bytes(crc, "big"), "PNG が壊れています。")
        if kind == b"IHDR":
            width, height, depth, color = struct.unpack(">IIBB", data[:10])
            check((width, height, depth, color) == (1024, 1024, 8, 2),
                  "AppIcon は 1024×1024 の透過なし RGB PNG にしてください。")
        check(kind != b"tRNS", "AppIcon に透過色があります。")
        p += length + 12
        if kind == b"IEND":
            end = True
            break
    check(end and p == len(raw), "AppIcon を読み取れません。")


def run():
    project = (PROJ / "project.pbxproj").read_text(encoding="utf-8")
    # Runway sets the team and build number but expects the ID in the project.
    bundle = os.environ.get("RW_BUNDLE_ID")
    if bundle:
        ids = re.findall(r'(?m)^\s*PRODUCT_BUNDLE_IDENTIFIER\s*=\s*"?([^";\s]+)"?\s*;', project)
        check(len(ids) == 2 and set(ids) == {bundle},
              "Runway と Xcode の Bundle ID が一致しません。Debug と Release を確認してください。")
    scheme = ET.parse(PROJ / "xcshareddata/xcschemes/BeautyRepo.xcscheme")
    check(scheme.find("ArchiveAction").get("buildConfiguration") == "Release",
          "Archive には Release を選んでください。")
    ref = scheme.find(".//BuildActionEntry[@buildForArchiving='YES']/BuildableReference")
    check(ref is not None and ref.get("BlueprintIdentifier") in project
          and ref.get("BuildableName") == "BeautyRepo.app", "共有スキームを確認してください。")
    for token in ("PBXResourcesBuildPhase", "PBXSourcesBuildPhase",
                  "ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon", "BeautyRepo/Info.plist"):
        check(token in project, "Xcode の設定を確認してください。 " + token)
    source = list(APP.glob("*.swift"))
    check(len(source) >= 5 and sum("@main" in f.read_text(encoding="utf-8") for f in source) == 1,
          "Swift アプリの起動ファイルを確認してください。")
    for resource in [*source, APP / "Assets.xcassets", APP / "DeviceBridge.js",
                     APP / "PrivacyInfo.xcprivacy", APP / "Web"]:
        check(resource.exists() and resource.name in project, "プロジェクトに見つかりません。 " + resource.name)
    info = plist(APP / "Info.plist")
    for key in ("NSCameraUsageDescription", "NSPhotoLibraryUsageDescription",
                "NSPhotoLibraryAddUsageDescription"):
        check(len(info.get(key, "").strip()) > 10, "利用目的がありません。 " + key)
    for key, value in [("CFBundleIdentifier", "PRODUCT_BUNDLE_IDENTIFIER"),
                       ("CFBundleVersion", "CURRENT_PROJECT_VERSION"),
                       ("CFBundleShortVersionString", "MARKETING_VERSION")]:
        check(info[key] == "$(" + value + ")" and value in project, "ビルド設定を確認してください。 " + key)
    policy = plist(APP / "PrivacyInfo.xcprivacy")
    check(policy["NSPrivacyTracking"] is False and not policy["NSPrivacyTrackingDomains"],
          "トラッキングの設定を再確認してください。")
    options = plist(ROOT / "ExportOptions.plist")
    check(options["method"] == "app-store-connect" and options["destination"] == "upload"
          and options["signingStyle"] == "automatic", "署名と送信先を確認してください。")
    check_icon()
    html = (APP / "Web/index.html").read_text(encoding="utf-8")
    check(all(key in html for key in ("<main>", "Content-Security-Policy", "__beautyFaceWorkerURL",
                                      "data:image/webp;base64,", "messageHandlers", "worker-src blob:")),
          "内蔵のアプリと顔検出モデルを確認してください。")
    check(not re.search(r'<(?:script|link|img)\b[^>]*\s(?:src|href)=["\']https?://', html, re.I),
          "外部の起動用ファイルが指定されています。")
    for filename in ("NOTICE.txt", "LICENSE.txt"):
        check((APP / "Web" / filename).stat().st_size > 500, "ライセンスがありません。 " + filename)
    for item in APP.rglob("*"):
        check(item.suffix.lower() not in (".p8", ".p12", ".mobileprovision", ".pem", ".key"),
              "秘密鍵やプロファイルをアプリに同梱しないでください。")
    print("事前検査 OK  •  Release スキーム、設定、権限、アイコン、内蔵アプリ、ライセンス")
    print("署名、実機動作、App Store Connect の登録状況はこの検査に含まれません。")


if __name__ == "__main__":
    try:
        run()
    except (ValueError, KeyError, OSError, ET.ParseError, plistlib.InvalidFileException, struct.error) as exc:
        sys.exit("事前検査で問題が見つかりました。 " + str(exc))
