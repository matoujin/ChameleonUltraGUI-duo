#!/usr/bin/env bash
# Patch an unsigned Runner.app so iOS 27.x / LiveContainer treat it as built
# with the iOS 27.1+ SDK (native edge-to-edge on iPhone Duo inner + outer).
set -euo pipefail

APP="${1:?usage: $0 <Runner.app>}"
PLIST="${APP}/Info.plist"
SDK_NAME="iphoneos27.1"
SDK_VERSION="27.1"
MINOS_VERSION="16.1"
BUNDLE_ID="run.chameleon.gui.duo"
XCODE_VERSION="2710"
XCODE_BUILD="27A9275"
PLATFORM_BUILD="24A94232"

if [[ ! -d "$APP" || ! -f "$PLIST" ]]; then
  echo "error: Runner.app or Info.plist missing at $APP" >&2
  exit 1
fi

plist_set() {
  local key="$1"
  local type="$2"
  local value="$3"
  if /usr/libexec/PlistBuddy -c "Print :${key}" "$PLIST" >/dev/null 2>&1; then
    /usr/libexec/PlistBuddy -c "Set :${key} ${value}" "$PLIST"
  else
    /usr/libexec/PlistBuddy -c "Add :${key} ${type} ${value}" "$PLIST"
  fi
}

plist_delete() {
  local key="$1"
  if /usr/libexec/PlistBuddy -c "Print :${key}" "$PLIST" >/dev/null 2>&1; then
    /usr/libexec/PlistBuddy -c "Delete :${key}" "$PLIST"
  fi
}

echo "Patching Info.plist SDK metadata -> ${SDK_NAME} / ${SDK_VERSION} (${BUNDLE_ID})"
plist_set "DTSDKName" string "$SDK_NAME"
plist_set "DTPlatformName" string "iphoneos"
plist_set "DTPlatformVersion" string "$SDK_VERSION"
plist_set "DTSDKBuild" string "$PLATFORM_BUILD"
plist_set "DTXcode" string "$XCODE_VERSION"
plist_set "DTXcodeBuild" string "$XCODE_BUILD"
plist_set "DTCompiler" string "com.apple.compilers.llvm.clang.1_0"
plist_set "DTPlatformBuild" string "$PLATFORM_BUILD"
plist_set "MinimumOSVersion" string "$MINOS_VERSION"
plist_set "CFBundleIdentifier" string "$BUNDLE_ID"

plist_delete "UIRequiresFullScreen"
plist_delete "UILaunchStoryboardName"
plist_delete "UILaunchImageFile"
plist_delete "UILaunchImages"
if ! /usr/libexec/PlistBuddy -c "Print :UILaunchScreen" "$PLIST" >/dev/null 2>&1; then
  /usr/libexec/PlistBuddy -c "Add :UILaunchScreen dict" "$PLIST"
fi

rm -rf "${APP}/Base.lproj/LaunchScreen.storyboardc" "${APP}/LaunchScreen.storyboardc"
find "${APP}" -type d -name 'LaunchScreen.storyboardc' -prune -exec rm -rf {} + 2>/dev/null || true

patch_macho() {
  local binary="$1"
  [[ -f "$binary" ]] || return 0
  file "$binary" | grep -q "Mach-O" || return 0
  local tmp="${binary}.sdkpatch"
  if vtool -set-build-version ios "$MINOS_VERSION" "$SDK_VERSION" -replace -output "$tmp" "$binary" 2>/dev/null; then
    mv "$tmp" "$binary"
    chmod +x "$binary"
  else
    rm -f "$tmp"
  fi
}

[[ -f "${APP}/Runner" ]] && patch_macho "${APP}/Runner"
if [[ -d "${APP}/Frameworks" ]]; then
  while IFS= read -r -d '' macho; do
    patch_macho "$macho"
  done < <(find "${APP}/Frameworks" -type f \( -name "*.dylib" -o -perm -111 \) -print0 2>/dev/null)
  while IFS= read -r -d '' fw; do
    name="$(basename "$fw" .framework)"
    patch_macho "${fw}/${name}"
  done < <(find "${APP}/Frameworks" -type d -name "*.framework" -print0 2>/dev/null)
fi

echo "SDK patch complete for $APP (bundle id=${BUNDLE_ID})"
