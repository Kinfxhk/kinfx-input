#!/usr/bin/env bash
# Automated Apple App Store & Developer ID compliance audit for mac/build/KINFX Input.app.
# Usage: mac/Tests/audit-compliance.sh [store|direct] [path/to/KINFX Input.app]
set -euo pipefail
FLAVOR=${1:-store}
APP=${2:-"$(cd "$(dirname "$0")/.." && pwd)/build/KINFX Input.app"}

PASS=0
FAIL=0
check() {
  local label=$1; shift
  if "$@" >/dev/null 2>&1; then
    echo "  [PASS] $label"
    PASS=$((PASS + 1))
  else
    echo "  [FAIL] $label" >&2
    FAIL=$((FAIL + 1))
  fi
}

echo "=== KINFX Compliance Audit ($FLAVOR): $APP ==="
PLIST="$APP/Contents/Info.plist"
BIN="$APP/Contents/MacOS/KINFXInput"
PRIV="$APP/Contents/Resources/PrivacyInfo.xcprivacy"
INFO_JSON="$APP/Contents/Resources/app-info.json"

check "App bundle exists" test -d "$APP"
check "Info.plist valid XML" plutil -lint "$PLIST"
check "PrivacyInfo.xcprivacy present & valid" plutil -lint "$PRIV"
check "PrivacyInfo declares FileTimestamp (C617.1)" grep -q "C617.1" "$PRIV"
check "PrivacyInfo declares SystemBootTime (35F9.1)" grep -q "35F9.1" "$PRIV"
check "PrivacyInfo declares NSPrivacyTracking=false" python3 -c "import plistlib;d=plistlib.load(open('$PRIV','rb'));assert d['NSPrivacyTracking'] is False and d['NSPrivacyCollectedDataTypes']==[]"
check "AppIcon.icns present" test -s "$APP/Contents/Resources/AppIcon.icns"
check "KINFX.tiff menu bar icon present" test -s "$APP/Contents/Resources/KINFX.tiff"
check "Info.plist CFBundleIconFile set" test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$PLIST")" = "AppIcon"
check "Info.plist LSApplicationCategoryType set" test "$(/usr/libexec/PlistBuddy -c 'Print :LSApplicationCategoryType' "$PLIST")" = "public.app-category.utilities"
check "Info.plist ITSAppUsesNonExemptEncryption=false" test "$(/usr/libexec/PlistBuddy -c 'Print :ITSAppUsesNonExemptEncryption' "$PLIST")" = "false"
check "Info.plist NSHumanReadableCopyright present" bash -c "/usr/libexec/PlistBuddy -c 'Print :NSHumanReadableCopyright' \"$PLIST\" | grep -q 'Copyright'"
check "Info.plist CFBundleVersion is strictly numeric" python3 -c "import plistlib,re;v=plistlib.load(open('$PLIST','rb'))['CFBundleVersion'];assert re.fullmatch(r'\d+(\.\d+){0,2}',str(v))"
check "Info.plist InputMethodConnectionName uses bundle-id prefix" test "$(/usr/libexec/PlistBuddy -c 'Print :InputMethodConnectionName' "$PLIST")" = "hk.kinfx.inputmethod.KINFXInput_Connection"
check "Info.plist DTSDKName metadata present" bash -c "/usr/libexec/PlistBuddy -c 'Print :DTSDKName' \"$PLIST\" | grep -q '^macosx'"

# Universal binary & clean library paths
check "Main binary is universal (arm64 + x86_64)" bash -c "lipo -archs \"$BIN\" | grep -q 'arm64' && lipo -archs \"$BIN\" | grep -q 'x86_64'"
check "librime.1.dylib is universal" bash -c "lipo -archs \"$APP/Contents/Frameworks/librime.1.dylib\" | grep -q 'arm64' && lipo -archs \"$APP/Contents/Frameworks/librime.1.dylib\" | grep -q 'x86_64'"
check "Zero Homebrew / local absolute dylib paths" bash -c "! otool -L \"$BIN\" \"$APP/Contents/Frameworks/librime.1.dylib\" \"$APP/Contents/Frameworks/rime-plugins/librime-lua.dylib\" | grep -E '^[[:space:]]+(/opt/homebrew|/usr/local|/Users/)'"

# Entitlements & code signature
check "codesign --verify --deep --strict" codesign --verify --deep --strict "$APP"
check "Entitlements: App Sandbox enabled" bash -c "codesign -d --entitlements - --xml \"$APP\" 2>/dev/null | grep -q 'com.apple.security.app-sandbox'"
check "Entitlements: Zero network entitlements" bash -c "! codesign -d --entitlements - --xml \"$APP\" 2>/dev/null | grep -q 'com.apple.security.network'"
check "Entitlements: Mach global-name matches Info.plist" bash -c "codesign -d --entitlements - --xml \"$APP\" 2>/dev/null | grep -q 'hk.kinfx.inputmethod.KINFXInput_Connection'"
check "Zero com.apple.quarantine xattr" bash -c "! xattr -lr \"$APP\" | grep -q 'com.apple.quarantine'"

# Legal / License disclosures & Mac-accurate UI strings
check "Bundled Licenses directory contains all 4 notice/license files" bash -c "test -s \"$APP/Contents/Resources/Licenses/kinfx-ime-LICENSE.txt\" && test -s \"$APP/Contents/Resources/Licenses/kinfx-ime-NOTICE.txt\" && test -s \"$APP/Contents/Resources/Licenses/lexicon-NOTICE.txt\" && test -s \"$APP/Contents/Resources/Licenses/rime-quick-LGPL-3.0.txt\""
check "Bundled app-info.json discloses CC BY 4.0, SCOWL, LGPL-3.0, BSD-3-Clause" python3 -c "import json;s=json.load(open('$INFO_JSON'))['license'];assert all(k in s for k in ('MIT','BSD-3-Clause','CC BY 4.0','SCOWL','LGPL-3.0'))"
check "Bundled app-info.json has ZERO Windows shortcut references" bash -c "! grep -qE 'Windows 行為|Alt\+Shift' \"$INFO_JSON\""

# No pbpaste / shell-spawn in Lua scripts
check "Zero io.popen / os.execute in bundled Lua scripts" bash -c "! grep -rnE 'io\.popen|os\.execute' \"$APP/Contents/Resources/data/lua/\""

if [[ $FLAVOR == store ]]; then
  check "[STORE] Zero buymeacoffee / donate URLs in bundled app-info.json" bash -c "! grep -qiE 'buymeacoffee|donate_url|donate_links' \"$INFO_JSON\""
  check "[STORE] Zero '支持…' external donate menu label in store binary" bash -c "! strings \"$BIN\" | grep -q 'buymeacoffee'"
  check "[STORE] No user-selected file entitlement in store flavor" bash -c "! codesign -d --entitlements - --xml \"$APP\" 2>/dev/null | grep -q 'files.user-selected'"
fi

echo "=== Summary: $PASS PASS, $FAIL FAIL ==="
[[ $FAIL -eq 0 ]]
