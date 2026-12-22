#!/bin/bash
# Prepare the Android release APK: keep arm64-v8a only, zipalign -P 16 (16 KB pages).
#
# Usage: sign-apk.sh <flutter apk> <out apk>
#
# Signing is optional and controlled by environment variables:
#   FADM_KEYSTORE    path to the keystore (e.g. a .jks). If unset, the output is UNSIGNED.
#   FADM_KEY_ALIAS   key alias inside the keystore (required when FADM_KEYSTORE is set)
#   FADM_KS_PASS     keystore password, e.g. "pass:secret" or "env:VAR" or "file:path"
#                    (optional: apksigner prompts if omitted)
#   FADM_KEY_PASS    key password (optional: defaults to the keystore password)
#
# Example (signed, v2+v3, no v1 JAR signature):
#   FADM_KEYSTORE=~/keys/fadm.jks FADM_KEY_ALIAS=fadm-loop \
#     ./sign-apk.sh app/build/app/outputs/flutter-apk/app-release.apk fadm-loop-1.0.0-arm64.apk
set -euo pipefail
cd "$(dirname "$0")"
IN=${1:?input apk}; OUT=${2:?output apk}
if [ -n "${ANDROID_HOME:-}" ] && ls -d "$ANDROID_HOME"/build-tools/* >/dev/null 2>&1; then
  BT=$(ls -d "$ANDROID_HOME"/build-tools/* | sort -V | tail -1)
else
  BT=$(dirname "$(command -v zipalign)")
fi
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

# Strip any v1 signature files and non-arm64 native libs.
python3 - "$IN" "$T/stripped.apk" <<'PY'
import sys, zipfile
zi = zipfile.ZipFile(sys.argv[1]); zo = zipfile.ZipFile(sys.argv[2], 'w')
for i in zi.infolist():
    n = i.filename
    if n.startswith('META-INF/') and n.upper().endswith(('.SF', '.RSA', '.DSA', '.EC', '.MF')):
        continue
    if n.startswith('lib/') and not n.startswith('lib/arm64-v8a/'):
        continue
    zo.writestr(i, zi.read(n), compress_type=i.compress_type)
zo.close()
PY
"$BT/zipalign" -f -P 16 4 "$T/stripped.apk" "$T/aligned.apk"

if [ -n "${FADM_KEYSTORE:-}" ]; then
  : "${FADM_KEY_ALIAS:?set FADM_KEY_ALIAS}"
  args=(sign --ks "$FADM_KEYSTORE" --ks-key-alias "$FADM_KEY_ALIAS"
        --v1-signing-enabled false --v2-signing-enabled true --v3-signing-enabled true)
  [ -n "${FADM_KS_PASS:-}" ] && args+=(--ks-pass "$FADM_KS_PASS")
  [ -n "${FADM_KEY_PASS:-}" ] && args+=(--key-pass "$FADM_KEY_PASS")
  "$BT/apksigner" "${args[@]}" --out "$OUT" "$T/aligned.apk"
  "$BT/zipalign" -c -P 16 4 "$OUT"
  "$BT/apksigner" verify -v --print-certs "$OUT" | head -12
else
  cp "$T/aligned.apk" "$OUT"
  "$BT/zipalign" -c -P 16 4 "$OUT" && echo "zipalign -P 16: OK"
  echo "UNSIGNED (set FADM_KEYSTORE and FADM_KEY_ALIAS to sign)."
fi
