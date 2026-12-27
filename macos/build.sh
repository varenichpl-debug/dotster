#!/bin/bash
set -euo pipefail
umask 022
cd "$(dirname "$0")"
target="${1:-$PWD/build/Dotster.app}"
if [[ -e "$target" || -L "$target" ]]; then
  printf 'Целевой файл уже существует: %s\n' "$target" >&2
  exit 1
fi
if ! /usr/bin/xcode-select -p >/dev/null 2>&1; then
  echo 'Для пересборки нужны уже установленные Xcode Command Line Tools.' >&2
  exit 1
fi
mkdir -p "$(dirname "$target")"
stage="$(mktemp -d "$(dirname "$target")/.dotster-build.XXXXXXXX")"
trap 'rm -rf -- "$stage"' EXIT
app="$stage/Dotster.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
# Build both native slices even when compiling on only one architecture.
sources=(Dotster.swift DotsterViews.swift DotsterStars.swift DotsterToolbar.swift LucideIcon.swift)
/usr/bin/swiftc -O -parse-as-library -module-name Dotster -target arm64-apple-macos14.0 "${sources[@]}" -o "$stage/Dotster-arm64"
/usr/bin/swiftc -O -parse-as-library -module-name Dotster -target x86_64-apple-macos14.0 "${sources[@]}" -o "$stage/Dotster-x86_64"
/usr/bin/lipo -create "$stage/Dotster-arm64" "$stage/Dotster-x86_64" -output "$app/Contents/MacOS/Dotster"
chmod 755 "$app/Contents/MacOS/Dotster"
cp Info.plist "$app/Contents/Info.plist"
cp Dotster.icns "$app/Contents/Resources/Dotster.icns"
mkdir -p "$app/Contents/Resources/Lucide"
cp Lucide/*.svg "$app/Contents/Resources/Lucide/"
cp ThirdPartyLicenses.txt "$app/Contents/Resources/"
/usr/bin/codesign --force --sign - "$app"
/usr/bin/codesign --verify --strict --verbose=2 "$app"
"$app/Contents/MacOS/Dotster" --cli self-test
mv -n "$app" "$target"
test -x "$target/Contents/MacOS/Dotster"
printf 'Готово: %s\n' "$target"
