#!/usr/bin/env bash
# Slim AYA release APK: no embedded Tailscale, no GPT-Live WebRTC, no wake-word
# sherpa/onnxruntime stack. Signs with the debug key on the ".dev" id so it
# upgrades an installed debug build in place.
set -euo pipefail
cd "$(dirname "$0")/.."

export PATH="/Volumes/扩展盘/tools/go/bin:/Users/chinakids/flutter/bin:$PATH"
export ANDROID_HOME=/opt/homebrew/share/android-commandlinetools
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export JAVA_HOME=/opt/homebrew/Cellar/openjdk@17/17.0.20.1/libexec/openjdk.jdk/Contents/Home
export PUB_CACHE=/Volumes/扩展盘/tools/pub-cache
export GRADLE_USER_HOME=/Volumes/扩展盘/tools/gradle
export GOPATH=/Volumes/扩展盘/tools/gopath
export GOMODCACHE="$GOPATH/pkg/mod"
export GOCACHE=/Volumes/扩展盘/tools/gocache
export GOPROXY=https://goproxy.cn,direct
export FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn
export PUB_HOSTED_URL=https://pub.flutter-io.cn
export ARES_EMBEDDED_TAILSCALE=false

flutter build apk --release --target-platform android-arm64 --split-per-abi --no-pub \
  --dart-define=ARES_EMBEDDED_TAILSCALE=false \
  --dart-define=ARES_GPT_LIVE=false "$@"

ls -la build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
