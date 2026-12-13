#!/bin/bash
# Builds dist/Shelf.app and dist/Shelf-<version>-arm64.dmg for Apple Silicon (macOS 26+).
#
# Signing priority:
#   SIGN_IDENTITY env -> first "Developer ID Application" certificate in Keychain -> ad-hoc ("-")
# Developer ID builds automatically enable hardened runtime and secure timestamp.
#
# Notarization options (when NOTARIZE=1):
#   NOTARY_PROFILE=<keychain-profile>
#   OR ASC_ISSUER_ID=<uuid> (auto-detects ~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8)
#
# Examples:
#   VERSION=0.1.0 ./scripts/build-app.sh
#   VERSION=0.1.0 NOTARIZE=1 NOTARY_PROFILE=notary ./scripts/build-app.sh
#   VERSION=0.1.0 NOTARIZE=1 ASC_ISSUER_ID=<uuid> ./scripts/build-app.sh
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-0.1.0}"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-/tmp/shelf-clang-cache}"
export SWIFTPM_MODULECACHE_OVERRIDE="${SWIFTPM_MODULECACHE_OVERRIDE:-/tmp/shelf-swiftpm-cache}"

mkdir -p Resources docs dist
if [ ! -d Resources/AppIcon.icon ]; then
  swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" scripts/make-icon.swift Resources/AppIcon.icon
fi

swift build --disable-sandbox -c release --arch arm64
BIN_DIR="$(swift build --disable-sandbox -c release --arch arm64 --show-bin-path)"
BIN="$BIN_DIR/Shelf"
CLI_BIN="$BIN_DIR/shelf-cli"
APP="$PWD/dist/Shelf.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Shelf"
# `shelf` CLI lives in Contents/Helpers so it never collides with Contents/MacOS/Shelf on case-insensitive APFS.
cp "$CLI_BIN" "$APP/Contents/Helpers/shelf"
cp "$CLI_BIN" "$PWD/dist/shelf-cli"

# macOS 26 分层图标编译为 Assets.car 和兼容的 AppIcon.icns
ICON_TMP="$(mktemp -d)"
xcrun actool Resources/AppIcon.icon --compile "$ICON_TMP" --app-icon AppIcon --platform macosx \
  --minimum-deployment-target 26.0 --output-partial-info-plist "$ICON_TMP/partial.plist" >/dev/null
cp "$ICON_TMP/Assets.car" "$ICON_TMP/AppIcon.icns" "$APP/Contents/Resources/"
sips -s format png -Z 512 "$ICON_TMP/AppIcon.icns" --out docs/icon.png >/dev/null
rm -rf "$ICON_TMP"

# 本地化显示名：中文系统显示「图床管家」，英文系统显示「Shelf」，聚焦里中英文名均可搜到
cp -R Resources/zh-Hans.lproj Resources/en.lproj "$APP/Contents/Resources/"

sed "s/__VERSION__/$VERSION/g" Resources/Info.plist.template > "$APP/Contents/Info.plist"

IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)}"
IDENTITY="${IDENTITY:--}"

SIGN=(codesign --force --sign "$IDENTITY")
[ "$IDENTITY" != "-" ] && SIGN+=(--options runtime --timestamp)

# Inside-out signing: helper CLI first, then the outer .app bundle
"${SIGN[@]}" "$APP/Contents/Helpers/shelf"
"${SIGN[@]}" "$APP"
codesign --verify --strict --deep "$APP"
echo "Signed $APP with: $IDENTITY"

notarize() {
  [ "$IDENTITY" != "-" ] || { echo "Notarization requires a Developer ID Application certificate" >&2; exit 1; }
  local auth=()
  if [ -n "${NOTARY_PROFILE:-}" ]; then
    auth=(--keychain-profile "$NOTARY_PROFILE")
  else
    local key_path="${ASC_KEY_PATH:-$(ls "$HOME"/.appstoreconnect/private_keys/AuthKey_*.p8 2>/dev/null | head -n 1 || true)}"
    local key_id="${ASC_KEY_ID:-}"
    if [ -z "$key_id" ] && [ -n "$key_path" ]; then
      key_id="$(basename "$key_path" | sed -E 's/^AuthKey_([^.]+)\.p8$/\1/')"
    fi
    if [ -z "$key_path" ] || [ -z "$key_id" ] || [ -z "${ASC_ISSUER_ID:-}" ]; then
      echo "Error: Set NOTARY_PROFILE=<profile> OR ASC_ISSUER_ID=<uuid> (auto-detected key: ${key_path:-none})." >&2
      exit 1
    fi
    auth=(--key "$key_path" --key-id "$key_id" --issuer "${ASC_ISSUER_ID}")
  fi

  local out id
  out="$(xcrun notarytool submit "$1" "${auth[@]}" --wait 2>&1)" || true
  echo "$out" | grep -E "id:|status:" | head -4
  if ! echo "$out" | grep -q "status: Accepted"; then
    id="$(echo "$out" | sed -n 's/^ *id: //p' | head -1)"
    [ -n "$id" ] && xcrun notarytool log "$id" "${auth[@]}" >&2 || echo "$out" >&2
    exit 1
  fi
}

if [ "${NOTARIZE:-0}" = 1 ]; then
  ZIP="$(mktemp -d)/Shelf.zip"
  ditto -c -k --keepParent "$APP" "$ZIP"
  notarize "$ZIP"
  xcrun stapler staple -q "$APP"
  xcrun stapler validate "$APP" >/dev/null
  rm -f "$ZIP"
  echo "Notarized & stapled: $APP"
fi

if [ "${BUILD_DMG:-1}" = 1 ]; then
  DMG="$PWD/dist/Shelf-${VERSION}-arm64.dmg"
  STAGE="$(mktemp -d)"
  trap 'rm -rf "$STAGE"' EXIT
  ditto "$APP" "$STAGE/Shelf.app"
  ln -s /Applications "$STAGE/Applications"
  rm -f "$DMG"
  hdiutil create -quiet -volname "图床管家 $VERSION" -srcfolder "$STAGE" -format UDZO -ov "$DMG"
  [ "$IDENTITY" != "-" ] && codesign --force --sign "$IDENTITY" --timestamp "$DMG"
  if [ "${NOTARIZE:-0}" = 1 ]; then
    notarize "$DMG"
    xcrun stapler staple -q "$DMG"
    xcrun stapler validate "$DMG" >/dev/null
    echo "Notarized & stapled: $DMG"
  fi
  echo "DMG: $DMG"
  echo "SHA256: $(shasum -a 256 "$DMG" | cut -d' ' -f1)"
fi
