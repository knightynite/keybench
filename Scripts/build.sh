#!/bin/bash
# Builds KeyBench.app.
#
# Signing matters more here than in a typical app: the Input Monitoring permission is
# granted to a code signature, so a rebuild signed with a different identity loses the
# permission and prompts again. Keep KEYBENCH_IDENTITY stable across your own builds.
#
#   ./Scripts/build.sh                                  ad-hoc signed, fine for local use
#   KEYBENCH_IDENTITY="Developer ID Application: ..."    signed for distribution
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"

APP_NAME="KeyBench"
BUNDLE_ID="com.alcybr.KeyBench"
BUILD_DIR="${ROOT}/build"
APP="${BUILD_DIR}/${APP_NAME}.app"
CONTENTS="${APP}/Contents"
CONFIG="${KEYBENCH_CONFIG:-release}"
ARCH="${KEYBENCH_ARCH:-arm64}"

# Ad-hoc by default so a fresh clone builds with no certificate. Set KEYBENCH_IDENTITY
# to a Developer ID to produce something distributable.
IDENTITY="${KEYBENCH_IDENTITY:--}"

echo "Building ${APP_NAME} (${CONFIG}, ${ARCH})..."
swift build -c "${CONFIG}" --arch "${ARCH}"

BIN="$(swift build -c "${CONFIG}" --arch "${ARCH}" --show-bin-path)/${APP_NAME}"
[ -f "${BIN}" ] || { echo "executable not found at ${BIN}"; exit 1; }

rm -rf "${APP}"
mkdir -p "${CONTENTS}/MacOS" "${CONTENTS}/Resources"

cp "${BIN}" "${CONTENTS}/MacOS/${APP_NAME}"
cp "${ROOT}/Resources/Info.plist" "${CONTENTS}/Info.plist"
# Corpora ship as a plain directory read through Bundle.main rather than a nested
# resource bundle: fewer moving parts to sign.
cp -R "${ROOT}/Resources/corpora" "${CONTENTS}/Resources/corpora"
[ -f "${ROOT}/Resources/AppIcon.icns" ] && cp "${ROOT}/Resources/AppIcon.icns" "${CONTENTS}/Resources/"
printf 'APPL????' > "${CONTENTS}/PkgInfo"

if [ "${IDENTITY}" = "-" ]; then
    echo "Signing ad-hoc (set KEYBENCH_IDENTITY for a distributable build)"
    codesign --force --sign - \
        --entitlements "${ROOT}/Resources/KeyBench.entitlements" \
        --identifier "${BUNDLE_ID}" "${APP}"
else
    echo "Signing as: ${IDENTITY}"
    codesign --force --options runtime --timestamp \
        --entitlements "${ROOT}/Resources/KeyBench.entitlements" \
        --identifier "${BUNDLE_ID}" \
        --sign "${IDENTITY}" "${APP}"
fi

codesign --verify --strict --verbose=2 "${APP}" 2>&1 | sed 's/^/  /'

cat <<NOTE

Built ${APP}

Input Monitoring is granted per code signature. If the app stops seeing keyboards
after re-signing with a different identity, clear the stale grant:
  tccutil reset ListenEvent ${BUNDLE_ID}
NOTE
