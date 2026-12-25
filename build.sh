#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
case ${1:-build} in
  build|install|update|capture|test) ;;
  *) echo "Usage: ./build.sh [install|update|test|capture [--system]]" >&2; exit 2 ;;
esac

if [[ $(uname -s) != Darwin || $(uname -m) != arm64 ]] ||
   (( $(sw_vers -productVersion | cut -d. -f1) < 26 )); then
  echo "Tray needs macOS 26 or later on Apple silicon. Use a native Terminal window." >&2
  exit 1
fi
if ! sdk=$(xcrun --sdk macosx --show-sdk-version 2>/dev/null) ||
   ! xcrun --find swiftc >/dev/null 2>&1 || (( ${sdk%%.*} < 26 )); then
  echo "Install the latest Xcode Command Line Tools (xcode-select --install) or select Xcode 26 or later." >&2
  exit 1
fi

build="$PWD/.build"
mkdir -p "$build/cache"
flags=(-target arm64-apple-macos26.0 -module-cache-path "$build/cache" -swift-version 5 -parse-as-library)
if [[ ${1:-} == capture ]]; then
  xcrun swiftc "${flags[@]}" Sources/Intake.swift Sources/Transfer.swift Tests/NativeCapture.swift -o "$build/native-check"
  exec "$build/native-check" "${2:-}"
fi
webp=/opt/homebrew/opt/webp
appFlags=(-j 6)
if [[ -r "$webp/lib/libwebp.a" && -r "$webp/lib/libsharpyuv.a" && -r "$webp/COPYING" ]]; then
  appFlags+=(-D TRAY_WEBP "$webp/lib/libwebp.a" "$webp/lib/libsharpyuv.a")
else
  echo "Building without WebP export. Install webp with Homebrew to include it." >&2
fi
if [[ ${1:-} == test ]]; then
  xcrun swiftc "${flags[@]}" Sources/Intake.swift Tests/Watch.swift -o "$build/watch"
  "$build/watch"
  xcrun swiftc "${flags[@]}" "${appFlags[@]}" -D TESTS Sources/*.swift Tests/Checks.swift Tests/Dismissal.swift \
    Tests/Inbox.swift Tests/History.swift Tests/ImageDrops.swift Tests/RecentFileChecks.swift \
    Tests/ClipboardChecks.swift Tests/EditorChecks.swift Tests/SearchChecks.swift Tests/ToolChecks.swift \
    Tests/LibraryChecks.swift Tests/BatchChecks.swift Tests/PowerChecks.swift -o "$build/check"
  "$build/check"
  exit 0
fi

dest="${TRAY_BUILD_DIR:-$build}"
if [[ ${1:-} == install ]]; then
  dest="${TRAY_INSTALL_DIR:-$HOME/Applications}"
  if [[ -z ${TRAY_INSTALL_DIR:-} && -e /Applications/Tray.app ]]; then
    echo "Tray is already in /Applications. Quit it and move it aside before installing." >&2
    exit 1
  fi
  if [[ -e "$dest/Tray.app" || -L "$dest/Tray.app" ]]; then
    echo "Already installed at $dest/Tray.app. Quit Tray and move it aside first." >&2
    exit 1
  fi
fi

# Only expose a complete, verified bundle to Finder.
mkdir -p "$dest"
stage=$(mktemp -d "$dest/.tray-build.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/Tray.app"
echo "Building Tray…"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp -R Resources/Tray.icns Resources/Tour "$app/Contents/Resources/"
if [[ -r "$webp/COPYING" ]]; then cp "$webp/COPYING" "$app/Contents/Resources/WebP-LICENSE.txt"; fi
xcrun swiftc "${flags[@]}" "${appFlags[@]}" -O Sources/*.swift -o "$app/Contents/MacOS/Tray"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
if [[ ${1:-} == update ]]; then
  xcrun swiftc "${flags[@]}" Sources/UpdatePackage.swift Sources/UpdateInstall.swift \
    Installer/Upgrade.swift -o "$stage/upgrade"
  "$stage/upgrade" "$app"
elif [[ ${1:-} == install ]]; then
  mv -n "$app" "$dest/"
  if [[ -e "$app" ]]; then
    echo "Another install already exists at $dest/Tray.app." >&2
    exit 1
  fi
  echo "Installed $dest/Tray.app"
  if [[ ${TRAY_NO_OPEN:-0} != 1 ]]; then open "$dest/Tray.app"; fi
else
  if [[ -e "$dest/Tray.app" || -L "$dest/Tray.app" ]]; then
    mv "$dest/Tray.app" "$stage/previous.app"
  fi
  mv "$app" "$dest/Tray.app"
  echo "Built $dest/Tray.app"
fi
