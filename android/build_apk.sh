#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${ROOT_DIR}/dist"
BUILD_DIR="${ROOT_DIR}/build/android"
APK_NAME="${APK_NAME:-I-Wanna-Drift-v1.0.0.apk}"
ZIG_CMD="${ZIG_CMD:-zig}"

mkdir -p "${OUT_DIR}" "${BUILD_DIR}"

# 1. Locate Android SDK, Build-Tools, Platform & NDK
SDK_ROOT="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
if [[ -z "${SDK_ROOT}" ]]; then
  echo "ERROR: ANDROID_SDK_ROOT or ANDROID_HOME must be set." >&2
  exit 1
fi

BUILD_TOOLS_DIR="$(ls -d "${SDK_ROOT}"/build-tools/* | sort -V | tail -n 1)"
PLATFORM_JAR="$(ls "${SDK_ROOT}"/platforms/android-*/android.jar | sort -V | tail -n 1)"

NDK_ROOT="${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-${ANDROID_NDK:-}}}"
if [[ -z "${NDK_ROOT}" && -d "${SDK_ROOT}/ndk" ]]; then
  NDK_ROOT="$(ls -d "${SDK_ROOT}"/ndk/* | sort -V | tail -n 1)"
fi
if [[ -z "${NDK_ROOT}" || ! -d "${NDK_ROOT}" ]]; then
  echo "ERROR: Android NDK not found." >&2
  exit 1
fi

HOST_TAG="linux-x86_64"
TOOLCHAIN="${NDK_ROOT}/toolchains/llvm/prebuilt/${HOST_TAG}/bin"
GLUE_DIR="${NDK_ROOT}/sources/android/native_app_glue"

echo "=== I Wanna Drift Native Android Build ==="
echo "Zig:         $(${ZIG_CMD} version)"
echo "SDK:         ${SDK_ROOT}"
echo "Build-Tools: ${BUILD_TOOLS_DIR}"
echo "Platform:    ${PLATFORM_JAR}"
echo "NDK:         ${NDK_ROOT}"

# 2. Build Native Shared Libraries (Zig Core + NDK NativeActivity Glue) for 3 ABIs
build_abi() {
  local ABI="$1"
  local ZIG_TARGET="$2"
  local ZIG_CPU_FLAGS="$3"
  local NDK_CC="$4"

  echo "--- Building ABI: ${ABI} (Zig target: ${ZIG_TARGET}) ---"
  local ABI_BUILD="${BUILD_DIR}/${ABI}"
  local ABI_LIB="${BUILD_DIR}/apk_stage/lib/${ABI}"
  mkdir -p "${ABI_BUILD}" "${ABI_LIB}"

  # Compile 100% of Zig game engine + physics + low-poly meshes + GLES2 renderer
  # shellcheck disable=SC2086
  ${ZIG_CMD} build-obj "${ROOT_DIR}/src/android_entry.zig" \
    -target "${ZIG_TARGET}" \
    ${ZIG_CPU_FLAGS} \
    -O ReleaseFast \
    -fPIC \
    -femit-bin="${ABI_BUILD}/core.o"

  # Compile & link NDK NativeActivity glue + OpenSL ES synth + Zig core -> libiwannadrift.so
  "${TOOLCHAIN}/${NDK_CC}" \
    -O3 -fPIC -shared \
    -I"${GLUE_DIR}" \
    "${ROOT_DIR}/android/jni/android_glue.c" \
    "${GLUE_DIR}/android_native_app_glue.c" \
    "${ABI_BUILD}/core.o" \
    -Wl,-u,ANativeActivity_onCreate \
    -Wl,--no-undefined \
    -Wl,--gc-sections \
    -landroid -lEGL -lGLESv2 -lOpenSLES -llog -lm \
    -o "${ABI_LIB}/libiwannadrift.so"

  "${TOOLCHAIN}/llvm-strip" --strip-unneeded "${ABI_LIB}/libiwannadrift.so"
  ls -lh "${ABI_LIB}/libiwannadrift.so"
}

build_abi "arm64-v8a"   "aarch64-linux-android"  ""                  "aarch64-linux-android21-clang"
build_abi "armeabi-v7a" "arm-linux-androideabi"  "-mcpu=cortex_a7"   "armv7a-linux-androideabi21-clang"
build_abi "x86_64"      "x86_64-linux-android"   ""                  "x86_64-linux-android21-clang"

# 3. Compile & Link Android Resources + Binary Manifest via aapt2
echo "--- Compiling Android resources with aapt2 ---"
"${BUILD_TOOLS_DIR}/aapt2" compile \
  --dir "${ROOT_DIR}/android/res" \
  -o "${BUILD_DIR}/res.zip"

"${BUILD_TOOLS_DIR}/aapt2" link \
  -I "${PLATFORM_JAR}" \
  --manifest "${ROOT_DIR}/android/AndroidManifest.xml" \
  -o "${BUILD_DIR}/unaligned.apk" \
  "${BUILD_DIR}/res.zip"

# 4. Pack Native .so Libraries into APK
echo "--- Packing native Zig .so libraries into APK ---"
(
  cd "${BUILD_DIR}/apk_stage"
  zip -r -9 "${BUILD_DIR}/unaligned.apk" lib/
)

# 5. Zipalign
echo "--- Zipaligning APK ---"
"${BUILD_TOOLS_DIR}/zipalign" -f -p 4 \
  "${BUILD_DIR}/unaligned.apk" \
  "${BUILD_DIR}/aligned.apk"

# 6. Sign APK (APK Signature Scheme v1 + v2 + v3 for Android 5..15!)
# Uses the persistent repo signing keystore so future APK updates install in-place without uninstalling!
KEYSTORE="${KEYSTORE_PATH:-${ROOT_DIR}/android/iwannadrift-release.p12}"
KS_TYPE="PKCS12"
if [[ ! -f "${KEYSTORE}" ]]; then
  echo "--- Generating fallback signing keystore ---"
  KEYSTORE="${BUILD_DIR}/release.keystore"
  KS_TYPE="JKS"
  keytool -genkeypair -v \
    -keystore "${KEYSTORE}" \
    -alias iwannadrift \
    -keyalg RSA -keysize 2048 -validity 10000 \
    -storepass iwannadrift123 -keypass iwannadrift123 \
    -dname "CN=I Wanna Drift, OU=Games, O=I-Wanna-Drift, L=Tokyo, C=JP"
fi

echo "--- Signing APK with apksigner (keystore: ${KEYSTORE}) ---"
"${BUILD_TOOLS_DIR}/apksigner" sign \
  --ks "${KEYSTORE}" \
  --ks-type "${KS_TYPE}" \
  --ks-key-alias iwannadrift \
  --ks-pass pass:iwannadrift123 \
  --key-pass pass:iwannadrift123 \
  --out "${OUT_DIR}/${APK_NAME}" \
  "${BUILD_DIR}/aligned.apk"

echo "--- Verifying APK signature & certificate fingerprint ---"
"${BUILD_TOOLS_DIR}/apksigner" verify --verbose --print-certs "${OUT_DIR}/${APK_NAME}"

echo "=== SUCCESS! Built & signed APK: ==="
ls -lh "${OUT_DIR}/${APK_NAME}"
