#!/usr/bin/env bash
# Build KINFX Input for macOS (Command Line Tools + swiftc, or stage deps for Xcode).
#   mac/build.sh selftest              build and run the engine self-test
#   mac/build.sh app [store|direct|dev] build build/KINFX Input.app
#   mac/build.sh pkg                   Developer ID direct-install .pkg (~/Library/Input Methods)
#   mac/build.sh mas-pkg               Mac App Store component .pkg (/Applications, no scripts)
#   mac/build.sh xcode-prepare         fetch librime + prebuild data/ for mac/KINFXInput.xcodeproj
set -euo pipefail
cd "$(dirname "$0")"
ROOT=$(cd .. && pwd)
B=$PWD/build
mkdir -p "$B"

# librime 1.17.0 universal build with librime-lua (rime/librime release asset).
RIME_URL=https://github.com/rime/librime/releases/download/1.17.0/rime-33e7814-macOS-universal.tar.bz2
RIME_SHA=11d8dc663c6ec06d5ccb6111ba664a9e7b631b703ac6acd07cffbac664021850
R=$B/rime
fetch_rime() {
  if [[ ! -f $R/dist/lib/librime.1.dylib ]]; then
    curl -sfL -o "$B/rime.tar.bz2" "$RIME_URL"
    echo "$RIME_SHA  $B/rime.tar.bz2" | shasum -a 256 -c -
    rm -rf "$R" && mkdir -p "$R" && tar -xjf "$B/rime.tar.bz2" -C "$R"
  fi
}

# Shared data = rime-prelude + the KINFX schemas and dictionaries, prebuilt.
stage_data() {
  fetch_rime
  local D=$B/data
  rm -rf "$D" && mkdir -p "$D"
  cp "$ROOT"/engine/prelude/*.yaml "$D/"
  cp -R "$ROOT"/engine/rime/* "$D/"
  python3 - "$D/default.yaml" <<'EOF'
import re, sys
p = sys.argv[1]; s = open(p).read()
s2 = re.sub(r"schema_list:\n(  - schema: \w+\n)+", "schema_list:\n  - schema: kinfx_quick\n", s)
assert s2 != s
open(p, "w").write(s2)
EOF
  local U; U=$(mktemp -d)
  DYLD_LIBRARY_PATH=$R/dist/lib "$R/dist/bin/rime_deployer" --build "$U" "$D" "$D/build" >/dev/null 2>&1
  rm -rf "$U"
  for t in kinfx_quick kinfx_quick_phrase kinfx_en kinfx_names kinfx_assoc; do
    [[ -f $D/build/$t.table.bin ]] || { echo "prebuild failed: $t.table.bin missing" >&2; exit 1; }
  done
}

inject_sdk_metadata() {
  local PLIST=$1
  local SDK_VER SDK_BUILD XC_VER XC_BUILD XC_NUM
  SDK_VER=$(xcrun --sdk macosx --show-sdk-version 2>/dev/null || true)
  SDK_BUILD=$(xcrun --sdk macosx --show-sdk-build-version 2>/dev/null || true)
  XC_VER=$(xcodebuild -version 2>/dev/null | awk '/^Xcode /{print $2}' || true)
  XC_BUILD=$(xcodebuild -version 2>/dev/null | awk '/^Build version /{print $3}' || true)
  if [[ -n $SDK_VER ]]; then
    /usr/libexec/PlistBuddy -c "Delete :DTPlatformName" "$PLIST" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Add :DTPlatformName string macosx" "$PLIST"
    /usr/libexec/PlistBuddy -c "Delete :DTPlatformVersion" "$PLIST" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Add :DTPlatformVersion string $SDK_VER" "$PLIST"
    /usr/libexec/PlistBuddy -c "Delete :DTSDKName" "$PLIST" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Add :DTSDKName string macosx$SDK_VER" "$PLIST"
    /usr/libexec/PlistBuddy -c "Delete :DTCompiler" "$PLIST" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Add :DTCompiler string com.apple.compilers.llvm.clang.1_0" "$PLIST"
  fi
  if [[ -n $SDK_BUILD ]]; then
    /usr/libexec/PlistBuddy -c "Delete :DTSDKBuild" "$PLIST" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Add :DTSDKBuild string $SDK_BUILD" "$PLIST"
    /usr/libexec/PlistBuddy -c "Delete :DTPlatformBuild" "$PLIST" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Add :DTPlatformBuild string $SDK_BUILD" "$PLIST"
  fi
  if [[ -n $XC_VER ]]; then
    XC_NUM=$(python3 - "$XC_VER" <<'EOF'
import sys
parts = (sys.argv[1].split(".") + ["0", "0"])[:3]
print(f"{int(parts[0]):02d}{int(parts[1])}{int(parts[2])}")
EOF
    )
    /usr/libexec/PlistBuddy -c "Delete :DTXcode" "$PLIST" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Add :DTXcode string $XC_NUM" "$PLIST"
  fi
  if [[ -n $XC_BUILD ]]; then
    /usr/libexec/PlistBuddy -c "Delete :DTXcodeBuild" "$PLIST" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Add :DTXcodeBuild string $XC_BUILD" "$PLIST"
  fi
}

SW_FLAGS=(-O -whole-module-optimization -swift-version 5 -import-objc-header Sources/Shim/kx_shim.h -I "$R/dist/include")
compile_shim() {
  clang -O2 -Wall -Wextra -Wno-unused-parameter -c Sources/Shim/kx_shim.c -I "$R/dist/include" -o "$B/kx_shim.o" -arch arm64 -arch x86_64 -mmacosx-version-min=13.0
}

case "${1:-}" in
xcode-prepare)
  stage_data
  if [[ ! -f Resources/AppIcon.icns && -f "$ROOT/ios/App/Assets.xcassets/AppIcon.appiconset/Icon.png" ]]; then
    swift tools/make-app-icon.swift "$ROOT/ios/App/Assets.xcassets/AppIcon.appiconset/Icon.png" Resources/AppIcon.icns Resources/Assets.xcassets
  fi
  echo "prepared: $B/rime and $B/data"
  ;;
selftest)
  stage_data
  compile_shim
  swiftc "${SW_FLAGS[@]}" Sources/Engine/*.swift Tests/SelfTest/main.swift "$B/kx_shim.o" \
    -L "$R/dist/lib" -lrime -Xlinker -rpath -Xlinker "$R/dist/lib" -o "$B/kinfx-selftest"
  U=$(mktemp -d)
  "$B/kinfx-selftest" "$B/data" "$U"
  rm -rf "$U"
  ;;
app)
  FLAVOR=${2:-store}
  stage_data
  compile_shim
  APP="$B/KINFX Input.app"
  rm -rf "$APP"
  mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks/rime-plugins" "$APP/Contents/Resources/Licenses"
  SW_CMD=("${SW_FLAGS[@]}")
  [[ $FLAVOR == store ]] && SW_CMD+=(-DKINFX_STORE)
  for arch in arm64 x86_64; do
    swiftc "${SW_CMD[@]}" -target $arch-apple-macos13.0 Sources/Engine/*.swift Sources/App/*.swift "$B/kx_shim.o" \
      -L "$R/dist/lib" -lrime -framework InputMethodKit -framework Cocoa \
      -Xlinker -rpath -Xlinker @executable_path/../Frameworks -o "$B/KINFXInput-$arch"
  done
  lipo -create "$B/KINFXInput-arm64" "$B/KINFXInput-x86_64" -output "$APP/Contents/MacOS/KINFXInput"
  strip -x "$APP/Contents/MacOS/KINFXInput"
  cp -L "$R/dist/lib/librime.1.dylib" "$APP/Contents/Frameworks/librime.1.dylib"
  cp "$R/dist/lib/rime-plugins/librime-lua.dylib" "$APP/Contents/Frameworks/rime-plugins/"
  cp -R "$B/data" "$APP/Contents/Resources/data"
  cp "$ROOT"/engine/licenses/*.txt "$APP/Contents/Resources/Licenses/"
  cp Resources/PrivacyInfo.xcprivacy "$APP/Contents/Resources/PrivacyInfo.xcprivacy"
  if [[ ! -f Resources/AppIcon.icns && -f "$ROOT/ios/App/Assets.xcassets/AppIcon.appiconset/Icon.png" ]]; then
    swift tools/make-app-icon.swift "$ROOT/ios/App/Assets.xcassets/AppIcon.appiconset/Icon.png" Resources/AppIcon.icns Resources/Assets.xcassets
  fi
  cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

  # Stage app-info.json for macOS: promote Mac-specific help so zero Windows shortcuts
  # leak into macOS bundles, and strip external donation links for App Store builds.
  python3 - "$ROOT/app-info.json" "$APP/Contents/Resources/app-info.json" "$FLAVOR" <<'EOF'
import json, sys
src, dst, flavor = sys.argv[1], sys.argv[2], sys.argv[3]
data = json.load(open(src, encoding="utf-8"))
if data.get("help_mac"):
    data["help"] = data["help_mac"]
data.pop("help_mac", None)
if flavor == "store":
    data.pop("donate_url", None)
    data.pop("donate_links", None)
with open(dst, "w", encoding="utf-8") as f:
    json.dump(data, f, ensure_ascii=False, indent=2)
    f.write("\n")
EOF

  cp Resources/Info.plist "$APP/Contents/Info.plist"
  # Sync version & monotonically increasing numeric build number from app-info.json.
  APP_VER=$(python3 -c "import json;print(json.load(open('$ROOT/app-info.json'))['version'])")
  APP_BUILD=$(python3 -c "import json;d=json.load(open('$ROOT/app-info.json'));print(d.get('build', d['version'].split('.')[-1]))")
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $APP_VER" "$APP/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $APP_BUILD" "$APP/Contents/Info.plist"
  inject_sdk_metadata "$APP/Contents/Info.plist"

  swift tools/make-icon.swift "$APP/Contents/Resources/KINFX.tiff"
  # InfoPlist.strings is where TIS looks up the input-mode id. Without it the
  # System Settings row title is the raw mode identifier.
  for lproj in Resources/*.lproj; do
    cp -R "$lproj" "$APP/Contents/Resources/"
  done

  if [[ -n ${PROVISION_PROFILE:-} ]]; then
    cp "$PROVISION_PROFILE" "$APP/Contents/embedded.provisionprofile"
  fi

  ENT=Resources/KINFXInput-$FLAVOR.entitlements
  [[ -f $ENT ]] || { echo "unknown flavor $FLAVOR" >&2; exit 2; }

  # Strip extended attributes (quarantine/provenance/FinderInfo) prior to signing.
  xattr -cr "$APP"

  SIGN=${SIGN_ID:--}
  if [[ $SIGN == - ]]; then
    OPTS=(--force --timestamp=none --sign -)
  elif [[ $FLAVOR == store ]]; then
    OPTS=(--force --timestamp --sign "$SIGN")
  else
    OPTS=(--force --timestamp --options runtime --sign "$SIGN")
  fi
  codesign "${OPTS[@]}" "$APP/Contents/Frameworks/rime-plugins/librime-lua.dylib"
  codesign "${OPTS[@]}" "$APP/Contents/Frameworks/librime.1.dylib"
  codesign "${OPTS[@]}" --entitlements "$ENT" "$APP"
  codesign --verify --deep --strict "$APP"
  echo "built: $APP ($FLAVOR, v$APP_VER build $APP_BUILD, signed with $SIGN)"
  ;;
pkg)
  # Direct install package: per-user ~/Library/Input Methods, no sudo.
  # Pass SIGN_ID (Developer ID Application SHA-1/name) and PKG_SIGN_ID (Developer ID Installer SHA-1/name);
  # notarise with NOTARY_PROFILE (xcrun notarytool store-credentials name).
  bash "$PWD/build.sh" app direct
  VER=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$B/KINFX Input.app/Contents/Info.plist")
  P=$B/pkgroot; rm -rf "$P" && mkdir -p "$P" && cp -R "$B/KINFX Input.app" "$P/"
  xattr -cr "$P"
  OUT=$B/KINFX-Input-$VER-macOS.pkg
  # Component installs relative to the chosen domain; distribution.xml allows only the
  # current user's home, so the app lands in ~/Library/Input Methods without admin.
  pkgbuild --root "$P" --component-plist Resources/component.plist --identifier hk.kinfx.inputmethod.KINFXInput.pkg --version "$VER" --install-location "Library/Input Methods" --scripts Resources/pkg-scripts "$B/KINFXInput-component.pkg"
  PRODOPTS=(--distribution Resources/distribution.xml --package-path "$B")
  [[ -n ${PKG_SIGN_ID:-} ]] && PRODOPTS+=(--sign "$PKG_SIGN_ID")
  productbuild "${PRODOPTS[@]}" "$OUT"
  if [[ -n ${NOTARY_PROFILE:-} ]]; then
    xcrun notarytool submit "$OUT" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$OUT"
    spctl -a -vv -t install "$OUT"
  fi
  echo "built: $OUT (signed: ${PKG_SIGN_ID:-no}, notarised: ${NOTARY_PROFILE:+yes})"
  ;;
mas-pkg)
  # Mac App Store component package: installs strictly into /Applications, zero scripts.
  # Set SIGN_ID ("Apple Distribution: ..." or "3rd Party Mac Developer Application: ..."),
  # MAS_PKG_SIGN_ID ("3rd Party Mac Developer Installer: ..."), and PROVISION_PROFILE.
  bash "$PWD/build.sh" app store
  VER=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$B/KINFX Input.app/Contents/Info.plist")
  OUT=$B/KINFX-Input-$VER-MAS.pkg
  PRODOPTS=(--component "$B/KINFX Input.app" /Applications)
  [[ -n ${MAS_PKG_SIGN_ID:-} ]] && PRODOPTS+=(--sign "$MAS_PKG_SIGN_ID")
  productbuild "${PRODOPTS[@]}" "$OUT"
  echo "built: $OUT (MAS signed: ${MAS_PKG_SIGN_ID:-no})"
  ;;
*)
  echo "usage: $0 selftest | app [store|direct|dev] | pkg | mas-pkg | xcode-prepare" >&2; exit 2 ;;
esac
