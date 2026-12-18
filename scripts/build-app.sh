#!/bin/zsh
# Builds KSeF.app ad hoc, optionally re-signs it with a signing identity, verifies it and optionally installs it.
# The identity is never stored: pass its full name or SHA-1 as shown by `security find-identity -v -p codesigning`.
# Usage: scripts/build-app.sh [--install] [signing-identity]

REPO=${0:A:h:h}
source ${0:A:h}/install-app.zsh || exit 1
INSTALL=0
IDENTITY=

for arg in "$@"; do
  if [[ $arg == --install ]]; then
    INSTALL=1
  elif [[ $arg != -* && -z $IDENTITY ]]; then
    IDENTITY=$arg
  else
    echo "usage: scripts/build-app.sh [--install] [signing-identity]" >&2
    exit 1
  fi
done

cd $REPO || exit 1
APP=$REPO/widget/build/Build/Products/Release/KSeF.app
EXTENSION=$APP/Contents/PlugIns/KsefWidgetExtension.appex

# Fails unless the bundle has the hardened runtime and no get-task-allow entitlement.
check_hardened() {
  codesign -d --verbose=2 "$1" 2>&1 | grep -q 'flags=.*runtime' \
    || { echo "error: $1 is not signed with the hardened runtime" >&2; return 1; }
  codesign -d --entitlements - --xml "$1" 2>/dev/null | grep -q com.apple.security.get-task-allow \
    && { echo "error: $1 has the com.apple.security.get-task-allow entitlement" >&2; return 1; }
  return 0
}

# Fails unless the bundle's entitlements equal the expected .entitlements file, or are empty when none is given.
# Compares normalised plists, never identities, so it holds for any signature.
check_entitlements() {
  local bundle=$1 expected=${2:-} actual wanted raw
  raw=$(codesign -d --entitlements - --xml "$bundle" 2>/dev/null) \
    || { echo "error: codesign could not read the entitlements of $bundle" >&2; return 1; }
  if [[ -n $raw ]]; then
    actual=$(print -r -- "$raw" | plutil -convert xml1 -o - - 2>/dev/null) || actual=$raw
  fi
  if [[ -n $expected ]]; then
    wanted=$(plutil -convert xml1 -o - "$expected" 2>/dev/null)
    [[ -n $wanted ]] || { echo "error: $expected is missing, unreadable or empty" >&2; return 1; }
  fi
  if [[ "$actual" != "$wanted" ]]; then
    echo "error: $bundle entitlements differ from ${expected:-none}" >&2
    return 1
  fi
  return 0
}

xcodegen generate --spec widget/project.yml --project widget || exit 1
# Clean: an incremental build can keep a stale, unhardened extension inside the app.
BUILD_LOG=$(mktemp -t ksef-build) || exit 1
xcodebuild -project widget/KsefWidget.xcodeproj -scheme KsefWidget -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath widget/build -quiet \
  KSEF_BUILD="$(git -C "$REPO" describe --always --dirty)" CURRENT_PROJECT_VERSION="$(git -C "$REPO" rev-list --count HEAD)" \
  clean build > $BUILD_LOG 2>&1
BUILD_STATUS=$?
cat $BUILD_LOG
if (( BUILD_STATUS != 0 )); then rm -f $BUILD_LOG; exit 1; fi
# Our own sources must compile without warnings (SDK notes elsewhere are not ours to fix).
if grep -qE "^$REPO/widget/[^ ]*: warning:" $BUILD_LOG; then
  echo "error: the build has warnings in widget/ sources (listed above)" >&2
  rm -f $BUILD_LOG
  exit 1
fi
rm -f $BUILD_LOG

if [[ -n $IDENTITY ]]; then
  codesign --force --sign "$IDENTITY" --options runtime --entitlements widget/Extension/Extension.entitlements "$EXTENSION" || exit 1
  codesign --force --sign "$IDENTITY" --options runtime "$APP" || exit 1
fi

codesign --verify --deep --strict "$APP" || exit 1
check_hardened "$APP" || exit 1
check_hardened "$EXTENSION" || exit 1
echo "hardened runtime present and no get-task-allow in the app and the extension"
check_entitlements "$APP" || exit 1
check_entitlements "$EXTENSION" widget/Extension/Extension.entitlements || exit 1
echo "entitlements: none on the app, exactly widget/Extension/Extension.entitlements on the extension"
echo "signature verified; designated requirement (cdhash = ad hoc, certificate leaf[subject.OU] = Developer ID):"
codesign -dr - "$APP" 2>&1 | grep designated

if (( INSTALL )); then
  install_app local.ksef-daily-fetch.KsefWidget "$APP" ~/Applications/KSeF.app || exit 1
else
  $LSREGISTER -u "$APP"
  echo "built $APP (not installed); run scripts/build-app.sh --install to install it into ~/Applications"
fi
