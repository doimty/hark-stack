#!/usr/bin/env bash
# Build unsigned Hark Stack IPA (UIKit rewrite). Requires Xcode + xcodegen.
set -euo pipefail
cd "$(dirname "$0")/../ios"

command -v xcodegen >/dev/null || { echo "xcodegen required (brew install xcodegen)"; exit 1; }
xcodegen generate

DERIVED="${DERIVED_DATA:-$PWD/build/DerivedData}"
mkdir -p "$PWD/build"
xcodebuild -project HarkStack.xcodeproj -scheme HarkStack \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  IPHONEOS_DEPLOYMENT_TARGET=15.0 \
  build 2>&1 | tee "$PWD/build/xcodebuild.log"
if grep -q "built for newer iOS" "$PWD/build/xcodebuild.log"; then
  echo "::error::binary built for newer iOS than deployment target"; exit 1
fi

APP=$(find "$DERIVED/Build/Products/Release-iphoneos" -maxdepth 1 -name '*.app' -type d | head -n1)
[ -n "$APP" ] || { echo "app bundle not found"; exit 1; }

OUT_DIR="$PWD/build"
mkdir -p "$OUT_DIR/Payload"
rm -rf "$OUT_DIR/Payload/HarkStack.app"
cp -R "$APP" "$OUT_DIR/Payload/HarkStack.app"
# Unsigned packaging: strip signature, old-style icon PNGs (no Assets.car dependency)
rm -rf "$OUT_DIR/Payload/HarkStack.app/_CodeSignature"
ICON_SRC="HarkStack/Assets.xcassets/AppIcon.appiconset/icon-1024.png"
for spec in "AppIcon60x60@2x.png 120" "AppIcon60x60@3x.png 180" "AppIcon76x76@2x.png 152"; do
  set -- $spec
  sips -z "$2" "$2" "$ICON_SRC" --out "$OUT_DIR/Payload/HarkStack.app/$1" >/dev/null
done
rm -f "$OUT_DIR/hark-ios15-unsigned.ipa"
(cd "$OUT_DIR" && zip -qry hark-ios15-unsigned.ipa Payload)
echo "IPA: $OUT_DIR/hark-ios15-unsigned.ipa"
