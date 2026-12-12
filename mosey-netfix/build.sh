#!/usr/bin/env bash
# Reproducible CLI build script for MoseyNetFix.apk (zero Gradle overhead)
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
SDK_ROOT="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-/opt/homebrew/share/android-commandlinetools}}"
BUILD_TOOLS="${BUILD_TOOLS:-$(ls -d "$SDK_ROOT"/build-tools/* 2>/dev/null | sort -V | tail -n 1)}"
ANDROID_JAR="${ANDROID_JAR:-$(ls -d "$SDK_ROOT"/platforms/android-*/android.jar 2>/dev/null | sort -V | tail -n 1)}"
OUT_APK="${1:-$DIR/build/MoseyNetFix-v1.1.apk}"

if [ -z "$BUILD_TOOLS" ] || [ ! -x "$BUILD_TOOLS/aapt2" ]; then
    echo "ERROR: Android SDK build-tools not found (set ANDROID_SDK_ROOT or BUILD_TOOLS)." >&2
    exit 1
fi
if [ -z "$ANDROID_JAR" ] || [ ! -f "$ANDROID_JAR" ]; then
    echo "ERROR: android.jar not found (set ANDROID_SDK_ROOT or ANDROID_JAR)." >&2
    exit 1
fi

BUILD="$DIR/build"
rm -rf "$BUILD"
mkdir -p "$BUILD"/{stub-classes,classes,dex,res-flat}

# 1. Compile Xposed API stubs (compile-only)
javac --release 17 -cp "$ANDROID_JAR" -d "$BUILD/stub-classes" \
    $(find "$DIR/stubs" -name '*.java')

# 2. Compile module hook sources
javac --release 17 -cp "$ANDROID_JAR:$BUILD/stub-classes" -d "$BUILD/classes" \
    $(find "$DIR/src" -name '*.java')

# 3. Convert to DEX
"$BUILD_TOOLS/d8" --min-api 34 --lib "$ANDROID_JAR" --output "$BUILD/dex" \
    $(find "$BUILD/classes" -name '*.class')

# 4. Compile resources & package APK
"$BUILD_TOOLS/aapt2" compile --dir "$DIR/res" -o "$BUILD/res-flat/"
"$BUILD_TOOLS/aapt2" link \
    -I "$ANDROID_JAR" \
    --manifest "$DIR/AndroidManifest.xml" \
    -A "$DIR/assets" \
    -o "$BUILD/unsigned.apk" \
    "$BUILD/res-flat/"*.flat

cp "$BUILD/unsigned.apk" "$BUILD/with-dex.apk"
(cd "$BUILD/dex" && zip -q -j "$BUILD/with-dex.apk" classes.dex)

"$BUILD_TOOLS/zipalign" -f 4 "$BUILD/with-dex.apk" "$BUILD/aligned.apk"

# 5. Sign APK (uses user KEYSTORE or generates a local ephemeral debug keystore)
KEYSTORE="${KEYSTORE:-$BUILD/debug.keystore}"
if [ ! -f "$KEYSTORE" ]; then
    keytool -genkeypair -v -keystore "$KEYSTORE" \
        -storepass android -keypass android -alias androiddebugkey \
        -keyalg RSA -keysize 2048 -validity 10000 \
        -dname "CN=MoseyNetFix,O=OpenSource,C=US" >/dev/null 2>&1
fi

mkdir -p "$(dirname "$OUT_APK")"
"$BUILD_TOOLS/apksigner" sign \
    --ks "$KEYSTORE" \
    --ks-pass "pass:${KS_PASS:-android}" \
    --key-pass "pass:${KEY_PASS:-android}" \
    --out "$OUT_APK" \
    "$BUILD/aligned.apk"

echo "Built signed APK: $OUT_APK"
