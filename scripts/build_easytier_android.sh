#!/bin/sh
# Build Ares' embedded userspace EasyTier library for Android.
# No VpnService, TUN, system route, or unauthenticated proxy is produced.
set -eu

usage() {
  echo "usage: $0 --ndk ANDROID_NDK_HOME [--output DIR]" >&2
  exit 2
}

NDK=${ANDROID_NDK_HOME:-}
OUT=$PWD/build/easytier-android
while [ "$#" -gt 0 ]; do
  case "$1" in
    --ndk) NDK=$2; shift 2 ;;
    --output) OUT=$2; shift 2 ;;
    *) usage ;;
  esac
done
[ -n "$NDK" ] || usage
[ -d "$NDK/toolchains/llvm/prebuilt" ] || {
  echo "Android NDK not found at $NDK" >&2; exit 1;
}
EXPECTED_NDK=28.2.13676358
NDK_REVISION=$(awk -F'= ' '/^Pkg.Revision/{print $2}' "$NDK/source.properties")
[ "$NDK_REVISION" = "$EXPECTED_NDK" ] || {
  echo "Android NDK $EXPECTED_NDK is required; found ${NDK_REVISION:-unknown}" >&2; exit 1;
}
[ "$(go env GOVERSION)" = "go1.27.4" ] || {
  echo "Go 1.27.4 is required; found $(go env GOVERSION)" >&2; exit 1;
}

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
MODULE=$ROOT/native/easytier
PREBUILT=$(find "$NDK/toolchains/llvm/prebuilt" -mindepth 1 -maxdepth 1 -type d | LC_ALL=C sort | head -n 1)
[ -n "$PREBUILT" ] || { echo "NDK LLVM prebuilt toolchain missing" >&2; exit 1; }
case "$OUT" in /*) ;; *) OUT=$PWD/$OUT ;; esac
mkdir -p "$OUT"

build_abi() {
  ABI=$1; GOARCH=$2; GOARM_VALUE=$3; TRIPLE=$4
  DEST=$OUT/$ABI
  mkdir -p "$DEST"
  CC=$PREBUILT/bin/${TRIPLE}24-clang
  if [ "$GOARCH" = "arm" ]; then
    export GOARM=$GOARM_VALUE
  else
    unset GOARM || true
  fi
  [ -x "$CC" ] || { echo "NDK compiler missing: $CC" >&2; exit 1; }
  (
    cd "$MODULE"
    CGO_ENABLED=1 GOOS=android GOARCH=$GOARCH CC="$CC" \
      go build -buildmode=c-shared -trimpath -buildvcs=false \
      -ldflags='-s -w -buildid= -extldflags=-Wl,--build-id=none,-z,max-page-size=16384' \
      -o "$DEST/libares_easytier.so" .
  )
  rm -f "$DEST/libares_easytier.h"
}

build_abi arm64-v8a arm64 "" aarch64-linux-android
build_abi armeabi-v7a arm 7 armv7a-linux-androideabi
build_abi x86_64 amd64 "" x86_64-linux-android

echo "Built embedded EasyTier Android artifacts under $OUT"
