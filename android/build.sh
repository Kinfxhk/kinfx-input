#!/bin/bash
set -eu
cd "$(dirname "$0")"
: "${BT:=${ANDROID_HOME:?}/build-tools/35.0.1}"
: "${ANDROID_JAR:=${ANDROID_HOME:?}/platforms/android-35/android.jar}"
export PATH="${JAVA_HOME:?}/bin:$BT:$PATH"
mkdir -p build
out=$(mktemp -d build/job.XXXXXX)
trap 'rm -rf "$out"' EXIT
mkdir -p "$out"/{classes,test,assets,generated}
src=src/hk/kinfx/input/mobile
javac -encoding UTF-8 -d "$out/test" "$src"/{KeyboardLayout,Associations,QuickDictionary,QuickImeEngine,QuickRadicals,InputMode,KeyDrag,EmojiPage}.java tests/hk/kinfx/input/mobile/*.java
java -cp "$out/test" hk.kinfx.input.mobile.QuickImeTests
java -ea -cp "$out/test" hk.kinfx.input.mobile.KeyDragTest
java -ea -cp "$out/test" hk.kinfx.input.mobile.EmojiPageTest
java -cp "$out/test" hk.kinfx.input.mobile.TableParity ../engine/rime/kinfx_quick.dict.yaml
java -ea -cp "$out/test" hk.kinfx.input.mobile.AssociationTest
cp ../engine/rime/kinfx_assoc.dict.yaml ../engine/rime/kinfx_quick.dict.yaml ../engine/licenses/*.txt "$out/assets/"
aapt2 compile --dir res -o "$out/res.zip"
aapt2 link -I "$ANDROID_JAR" --manifest AndroidManifest.xml -A "$out/assets" --java "$out/generated" -o "$out/base.apk" "$out/res.zip"
javac -encoding UTF-8 --release 8 -cp "$ANDROID_JAR" -d "$out/classes" "$src"/*.java "$out/generated/hk/kinfx/input/mobile/R.java"
test -s "$out/classes/hk/kinfx/input/mobile/QuickService.class"
test -s "$out/classes/hk/kinfx/input/mobile/Setup.class"
jar cf "$out/app.jar" -C "$out/classes" .
d8 --min-api 26 --lib "$ANDROID_JAR" --output "$out" "$out/app.jar"
(cd "$out" && zip -q base.apk classes.dex)
zipalign -f 4 "$out/base.apk" "$out/aligned.apk"
key="$HOME/.android/kinfx-mobile-debug.jks"
if [ ! -f "$key" ]; then
  mkdir -p "$HOME/.android"
  (umask 077; keytool -genkeypair -keystore "$key" -storepass android -keypass android -alias androiddebugkey -keyalg RSA -keysize 2048 -validity 3650 -dname CN=AndroidDebug)
fi
apksigner sign --ks "$key" --ks-pass pass:android --out build/KINFX-Quick-debug.apk "$out/aligned.apk"
apksigner verify build/KINFX-Quick-debug.apk
