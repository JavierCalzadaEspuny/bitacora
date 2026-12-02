#!/bin/sh
set -eu
project_dir="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
build_dir="${DIARY_BUILD_DIR:-$project_dir/build}"
app_dir="$build_dir/Bitácora.app"
rm -rf "$app_dir"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources/BitacoraRuntime"
cp "$project_dir/INSTRUCTIONS.md" "$app_dir/Contents/Resources/BitacoraRuntime/INSTRUCTIONS.md"
cp "$project_dir/assets/Diary.icns" "$app_dir/Contents/Resources/Diary.icns"
if [ -n "${DIARY_AGENTSVIEW_SOURCE:-}" ]; then
    cp "$DIARY_AGENTSVIEW_SOURCE" "$app_dir/Contents/MacOS/agentsview"
    chmod 755 "$app_dir/Contents/MacOS/agentsview"
    cp "$project_dir/app/AGENTSVIEW-LICENSE.txt" "$app_dir/Contents/Resources/AGENTSVIEW-LICENSE.txt"
fi
sdk_path="$(xcrun --sdk macosx --show-sdk-path)"
find "$project_dir/app" -name '*.swift' -print0 | LC_ALL=C sort -z | xargs -0 \
    swiftc -parse-as-library -O -sdk "$sdk_path" -target "arm64-apple-macosx14.0" -lsqlite3 \
    -o "$app_dir/Contents/MacOS/Diary"
version="$(cat "$project_dir/VERSION")"
case "$version" in *[!0-9.]*|.*|*..*|*.) echo "Invalid version: $version" >&2; exit 1 ;; esac
plist="$app_dir/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Clear dict' "$plist"
/usr/libexec/PlistBuddy -c 'Add :CFBundleExecutable string Diary' "$plist"
/usr/libexec/PlistBuddy -c 'Add :CFBundleIdentifier string com.bitacora.app' "$plist"
/usr/libexec/PlistBuddy -c 'Add :CFBundleName string Bitácora' "$plist"
/usr/libexec/PlistBuddy -c 'Add :CFBundleDisplayName string Bitácora' "$plist"
/usr/libexec/PlistBuddy -c 'Add :CFBundleIconFile string Diary.icns' "$plist"
/usr/libexec/PlistBuddy -c 'Add :CFBundlePackageType string APPL' "$plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleShortVersionString string $version" "$plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleVersion string ${DIARY_BUILD_NUMBER:-1}" "$plist"
/usr/libexec/PlistBuddy -c 'Add :LSMinimumSystemVersion string 14.0' "$plist"
/usr/libexec/PlistBuddy -c 'Add :LSApplicationCategoryType string public.app-category.productivity' "$plist"
/usr/libexec/PlistBuddy -c 'Add :NSHighResolutionCapable bool true' "$plist"
/usr/libexec/PlistBuddy -c 'Add :NSDocumentsFolderUsageDescription string Bitácora saves and reads your Markdown diary entries in the folder you choose.' "$plist"
/usr/libexec/PlistBuddy -c 'Add :NSDesktopFolderUsageDescription string Bitácora saves and reads your Markdown diary entries if you choose a folder on your Desktop.' "$plist"
/usr/libexec/PlistBuddy -c 'Add :NSDownloadsFolderUsageDescription string Bitácora saves and reads your Markdown diary entries if you choose a folder in Downloads.' "$plist"
/usr/libexec/PlistBuddy -c 'Add :NSRemovableVolumesUsageDescription string Bitácora saves and reads your Markdown diary entries if you choose a folder on an external drive.' "$plist"
identity="${APPLE_DEVELOPER_IDENTITY:--}"
if [ -x "$app_dir/Contents/MacOS/agentsview" ]; then
    if [ "$identity" = '-' ]; then codesign --force --sign - --identifier com.bitacora.app.agentsview "$app_dir/Contents/MacOS/agentsview"; else codesign --force --options runtime --timestamp --sign "$identity" --identifier com.bitacora.app.agentsview "$app_dir/Contents/MacOS/agentsview"; fi
fi
if [ "$identity" = '-' ]; then codesign --force --sign - --identifier com.bitacora.app "$app_dir"; else codesign --force --options runtime --timestamp --sign "$identity" --identifier com.bitacora.app "$app_dir"; fi
codesign --verify --deep --strict --verbose=2 "$app_dir"
printf 'Built %s\n' "$app_dir"
