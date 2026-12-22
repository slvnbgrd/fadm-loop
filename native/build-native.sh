#!/bin/bash
# Cross-compile FFmpeg (GPL, with librubberband) and aubio's aubiotrack for Android.
# Usage: build-native.sh <abi>   (arm64-v8a | x86_64)
set -euo pipefail
ABI=${1:-arm64-v8a}
API=24
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$HERE/src
NDK=${ANDROID_HOME}/ndk/28.2.13676358
TC=$NDK/toolchains/llvm/prebuilt/linux-x86_64
case $ABI in
  arm64-v8a) TRIPLE=aarch64-linux-android; ARCH=aarch64; CPU=aarch64; ASMFLAG="";;
  x86_64)    TRIPLE=x86_64-linux-android;  ARCH=x86_64;  CPU=x86_64;  ASMFLAG="--disable-x86asm";;
  armeabi-v7a) TRIPLE=armv7a-linux-androideabi; ARCH=arm; CPU=armv7; ASMFLAG="--cpu=armv7-a --disable-neon --disable-asm"; BINTRIPLE=arm-linux-androideabi;;
esac
CC=$TC/bin/${TRIPLE}${API}-clang
CXX=$TC/bin/${TRIPLE}${API}-clang++
WORK=$HERE/work/$ABI
PREFIX=$HERE/prefix/$ABI
OUT=$HERE/jniLibs/$ABI
mkdir -p "$WORK" "$PREFIX" "$OUT"
J=${JOBS:-6}

# ---------- rubberband (static, builtin FFT + resampler, no deps) ----------
cat > "$WORK/cross.txt" <<CROSS
[binaries]
c = '$CC'
cpp = '$CXX'
ar = '$TC/bin/llvm-ar'
strip = '$TC/bin/llvm-strip'
pkg-config = 'false'
[host_machine]
system = 'android'
cpu_family = '$([ "$CPU" = armv7 ] && echo arm || echo $CPU)'
cpu = '$CPU'
endian = 'little'
CROSS
if [ ! -f "$PREFIX/lib/librubberband.a" ]; then
  rm -rf "$WORK/rb"
  meson setup "$WORK/rb" "$SRC/rubberband-4.0.0" --cross-file "$WORK/cross.txt" \
    --prefix "$PREFIX" --libdir lib --buildtype release --default-library static \
    -Dfft=builtin -Dresampler=builtin -Djni=disabled -Dladspa=disabled -Dlv2=disabled \
    -Dvamp=disabled -Dcmdline=disabled -Dtests=disabled
  ninja -C "$WORK/rb" -j$J install
fi
# ffmpeg needs libc++ for static rubberband
sed -i 's/^Libs: .*/Libs: -L${libdir} -lrubberband -static-libstdc++ -lm/' "$PREFIX/lib/pkgconfig/rubberband.pc"
sed -i '/^Libs.private/d' "$PREFIX/lib/pkgconfig/rubberband.pc"

# ---------- FFmpeg (minimal audio-only, GPL) ----------
if [ ! -f "$WORK/ff/ffmpeg" ]; then
  rm -rf "$WORK/ff"; mkdir -p "$WORK/ff"; cd "$WORK/ff"
  PKG_CONFIG_PATH=$PREFIX/lib/pkgconfig PKG_CONFIG_LIBDIR=$PREFIX/lib/pkgconfig \
  "$SRC/ffmpeg-7.1.1/configure" \
    --target-os=android --arch=$ARCH --enable-cross-compile \
    --cc="$CC" --cxx="$CXX" --ld="$CXX" --ar=$TC/bin/llvm-ar --nm=$TC/bin/llvm-nm \
    --ranlib=$TC/bin/llvm-ranlib --strip=$TC/bin/llvm-strip --pkg-config=pkg-config \
    --pkg-config-flags=--static --enable-pic $ASMFLAG \
    --disable-everything --disable-autodetect --disable-doc --disable-debug \
    --disable-ffplay --disable-ffprobe --enable-ffmpeg --disable-network \
    --disable-avdevice --disable-swscale --disable-postproc \
    --enable-gpl --enable-librubberband --enable-swresample --enable-avfilter \
    --enable-static --disable-shared --extra-ldexeflags="-static" \
    --enable-protocol=file,pipe \
    --enable-demuxer=mp3,aac,ogg,wav,w64,flac,mov,matroska,latm,aiff,asf \
    --enable-decoder=mp3,mp3float,mp2,mp2float,aac,aac_fixed,aac_latm,alac,vorbis,opus,flac,wmav1,wmav2,wmapro,pcm_u8,pcm_s16le,pcm_s16be,pcm_s24le,pcm_s24be,pcm_s32le,pcm_s32be,pcm_f32le,pcm_f32be,pcm_f64le \
    --enable-parser=mpegaudio,aac,aac_latm,vorbis,opus,flac \
    --enable-encoder=pcm_s16le --enable-muxer=wav,mp3 \
    --enable-filter=abuffer,abuffersink,aformat,anull,aresample,atrim,asetpts,rubberband,atempo,volume,afade,format,null,amix,apad
  make -j$J ffmpeg
fi
$TC/bin/llvm-strip -o "$OUT/libffmpeg.so" "$WORK/ff/ffmpeg"

# ---------- aubio + aubiotrack (static, built-in WAV reader, no deps) ----------
A=$SRC/aubio-0.4.9
mkdir -p "$WORK/aubio"
cat > "$WORK/aubio/config.h" <<CFG
#define HAVE_STDLIB_H 1
#define HAVE_UNISTD_H 1
#define HAVE_GETOPT_H 1
#define HAVE_STDIO_H 1
#define HAVE_MATH_H 1
#define HAVE_STRING_H 1
#define HAVE_ERRNO_H 1
#define HAVE_LIMITS_H 1
#define HAVE_STDARG_H 1
#define HAVE_C99_VARARGS_MACROS 1
#define HAVE_WAVREAD 1
#define HAVE_WAVWRITE 1
#define HAVE_MEMCPY_HACKS 1
CFG
SRCS=$(find "$A/src" -name '*.c')
$CC -O2 -static -I"$WORK/aubio" -I"$A/src" -include "$WORK/aubio/config.h" -DHAVE_CONFIG_H \
  -DPACKAGE="\"aubio\"" \
  $SRCS "$A/examples/aubiotrack.c" "$A/examples/utils.c" -I"$A/examples" -lm \
  -o "$WORK/aubio/aubiotrack"
$TC/bin/llvm-strip -o "$OUT/libaubiotrack.so" "$WORK/aubio/aubiotrack"
ls -la "$OUT"
