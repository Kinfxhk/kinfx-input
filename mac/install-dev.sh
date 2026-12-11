#!/usr/bin/env bash
# Developer install for KINFX Input on this Mac (user scope, no sudo):
#   mac/install-dev.sh            install build/KINFX Input.app and enable it
#   mac/install-dev.sh --remove   remove it and restore the input source lists
# macOS 26+ ignores TISEnableInputSource for an ad-hoc signed input method.
# The normalizer writes the one list System Settings uses and removes KINFX
# from the other list. Writing both makes Text Input Sources show it twice.
set -euo pipefail
cd "$(dirname "$0")"
ID=hk.kinfx.inputmethod.KINFXInput
MODE=$ID.Hant
DEST="$HOME/Library/Input Methods/KINFX Input.app"
BK="$HOME/Library/Application Support/KINFX Input dev"
mkdir -p "$BK"

if [[ ${1:-} == --remove ]]; then
  pkill -f "$DEST/Contents/MacOS/KINFXInput" || true
  for d in HIToolbox inputsources; do
    [[ -f $BK/$d.plist ]] && defaults import com.apple.$d "$BK/$d.plist"
  done
  rm -rf "$DEST"
  killall TextInputMenuAgent 2>/dev/null || true
  echo "removed; input source lists restored from $BK"
  exit 0
fi

[[ -d "build/KINFX Input.app" ]] || { echo "run mac/build.sh app first" >&2; exit 1; }
for d in HIToolbox inputsources; do
  [[ -f $BK/$d.plist ]] || defaults export com.apple.$d "$BK/$d.plist"
done
pkill -f "$DEST/Contents/MacOS/KINFXInput" || true
rm -rf "$DEST"
cp -R "build/KINFX Input.app" "$DEST"
# 安裝前先清走同 bundle id 嘅舊 registration（build／舊 dev 目錄殘留），否則
# 輸入法選單會顯示多個 KINFX Input。只留正式 $DEST。
LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
"$LSREG" -dump 2>/dev/null | grep -E '^path:' | sed -E 's/^path: +//; s/ +\(0x[0-9a-f]+\)$//' \
  | grep -F 'KINFX Input.app' \
  | while IFS= read -r p; do
      [[ "$p" == "$DEST" ]] && continue
      "$LSREG" -u "$p" 2>/dev/null || true
    done
swiftc -O tools/kx-tis.swift -o build/kx-tis 2>/dev/null
build/kx-tis register "$DEST"
bash Resources/pkg-scripts/normalize-enabled-sources.sh "$ID" "$MODE"
killall TextInputMenuAgent 2>/dev/null || true
sleep 2
build/kx-tis select "$MODE"
build/kx-tis current
