#!/bin/sh
set -eu
project_dir="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
app_dir="$project_dir/build/Bitácora.app"
rm -rf "$app_dir"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources"
runtime_dir="$app_dir/Contents/Resources/DiaryRuntime"
mkdir -p "$runtime_dir/tools"
if [ -z "${DIARY_ENGINE_SOURCE:-}" ]; then
    cp "$project_dir/tools/export_day.py" "$project_dir/tools/run_diary.py" "$runtime_dir/tools/"
fi
cp "$project_dir/INSTRUCTIONS.md" "$runtime_dir/INSTRUCTIONS.md"
cp "$project_dir/README.md" "$runtime_dir/README.md"
if [ -n "${DIARY_AGENTSVIEW_SOURCE:-}" ]; then
    cp "$DIARY_AGENTSVIEW_SOURCE" "$app_dir/Contents/MacOS/agentsview"
    chmod 755 "$app_dir/Contents/MacOS/agentsview"
    cp "$project_dir/app/AGENTSVIEW-LICENSE.txt" "$app_dir/Contents/Resources/AGENTSVIEW-LICENSE.txt"
fi
cp "$project_dir/assets/Diary.icns" "$app_dir/Contents/Resources/Diary.icns"
architecture="${DIARY_ARCH:-$(uname -m)}"
swiftc -parse-as-library -O -target "${architecture}-apple-macosx14.0" \
    "$project_dir/app/DiaryApp.swift" "$project_dir/app/DiarySettings.swift" \
    "$project_dir/app/DiarySchedule.swift" -o "$app_dir/Contents/MacOS/Diary"
if [ -n "${DIARY_ENGINE_SOURCE:-}" ]; then
    cp "$DIARY_ENGINE_SOURCE" "$app_dir/Contents/MacOS/diary-engine"
    chmod 755 "$app_dir/Contents/MacOS/diary-engine"
fi
python3 - "$app_dir/Contents/Info.plist" "$project_dir" "${DIARY_ENGINE_SOURCE:-}" "$(cat "$project_dir/VERSION")" "${DIARY_BUILD_NUMBER:-1}" <<'PY'
import plistlib
import sys
import re

version = sys.argv[4]
if not re.fullmatch(r"\d+\.\d+\.\d+", version):
    raise SystemExit(f"Invalid Diary version: {version!r}; expected MAJOR.MINOR.PATCH.")
with open(sys.argv[1], "wb") as file:
    plistlib.dump({
        "CFBundleExecutable": "Diary",
        "CFBundleIdentifier": "com.diary.app",
        "CFBundleName": "Bitácora",
        "CFBundleDisplayName": "Bitácora",
        "CFBundleIconFile": "Diary.icns",
        "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": version,
        "CFBundleVersion": sys.argv[5],
        "NSHighResolutionCapable": True,
        "LSMinimumSystemVersion": "14.0",
        "DiaryProjectPath": "" if sys.argv[3] else sys.argv[2],
    }, file)
PY
printf 'Built %s\n' "$app_dir"
