#!/usr/bin/env bash
# Build unsigned Hark Stack IPA (UIKit rewrite). Requires Xcode + xcodegen.
set -euo pipefail
cd "$(dirname "$0")/../ios"

command -v xcodegen >/dev/null || { echo "xcodegen required (brew install xcodegen)"; exit 1; }
xcodegen generate

DERIVED="${DERIVED_DATA:-$PWD/build/DerivedData}"
xcodebuild -project HarkStack.xcodeproj -scheme HarkStack \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  IPHONEOS_DEPLOYMENT_TARGET=15.0 \
  build

APP=$(find "$DERIVED/Build/Products/Release-iphoneos" -maxdepth 1 -name '*.app' -type d | head -n1)
[ -n "$APP" ] || { echo "app bundle not found"; exit 1; }

OUT_DIR="$PWD/build"
mkdir -p "$OUT_DIR/Payload"
rm -rf "$OUT_DIR/Payload/HarkStack.app"
cp -R "$APP" "$OUT_DIR/Payload/HarkStack.app"
rm -f "$OUT_DIR/hark-ios15-unsigned.ipa"
(cd "$OUT_DIR" && zip -qry hark-ios15-unsigned.ipa Payload)
echo "IPA: $OUT_DIR/hark-ios15-unsigned.ipa"
