# Shared by build.sh and release.sh. Expects to run from the repository root.
NAME=Thrum
BUNDLE_ID=${BUNDLE_ID:-studio.nazaroff.thrum}
VERSION=$(cat VERSION)
BUILD_NUMBER=$(git rev-list --count HEAD 2>/dev/null || echo 1)
MIN_MACOS=14.2

# Developer ID keeps macOS permissions across rebuilds; without one, sign ad hoc.
IDENTITY=${SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application/ {print $2; exit}')}
[[ -n "$IDENTITY" ]] || IDENTITY=-

# assemble_app <path.app>; ARCHS="arm64 x86_64" for a universal binary.
assemble_app() {
  local app=$1
  local sources=(${(f)"$(find Sources -name '*.swift' | sort)"})
  rm -rf "${app:?}"
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
  local slices=()
  for arch in ${=ARCHS}; do
    echo "→ compiling $arch"
    swiftc -O -swift-version 5 -target "$arch-apple-macos$MIN_MACOS" -module-name Thrum \
      "${sources[@]}" -o "build/Thrum-$arch"
    slices+=("build/Thrum-$arch")
  done
  lipo -create "${slices[@]}" -output "$app/Contents/MacOS/Thrum"
  cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
  sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" -e "s/__BUNDLE_ID__/$BUNDLE_ID/" -e "s/__MIN_MACOS__/$MIN_MACOS/" \
    Resources/Info.plist > "$app/Contents/Info.plist"
}

# sign_app <path.app> [--release]: hardened runtime and a secure timestamp for notarization.
sign_app() {
  local app=$1
  if [[ "${2:-}" == --release ]]; then
    codesign --force --options runtime --timestamp --entitlements Resources/Thrum.entitlements --sign "$IDENTITY" "$app"
  else
    codesign --force --options runtime --timestamp=none --entitlements Resources/Thrum.entitlements --sign "$IDENTITY" "$app" >/dev/null 2>&1
  fi
}
