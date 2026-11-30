#!/bin/sh
set -eu
project_dir="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
if ! "${PYTHON:-python3}" -c 'import sys; sys.exit(sys.version_info < (3, 11))'; then
    echo "Python 3.11 or later is required; set PYTHON to a compatible interpreter." >&2
    exit 1
fi
build_dir="${DIARY_BUILD_DIR:-$project_dir/build}"
app_dir="$build_dir/Bitácora.app"
rm -rf "$app_dir"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources"
runtime_dir="$app_dir/Contents/Resources/DiaryRuntime"
mkdir -p "$runtime_dir/tools"
if [ -z "${DIARY_ENGINE_SOURCE:-}" ]; then
    cp "$project_dir/tools/export_day.py" "$project_dir/tools/run_diary.py" "$runtime_dir/tools/"
fi
cp "$project_dir/INSTRUCTIONS.md" "$runtime_dir/INSTRUCTIONS.md"
cp "$project_dir/docs/cli.md" "$runtime_dir/cli.md"
if [ -n "${DIARY_AGENTSVIEW_SOURCE:-}" ]; then
    cp "$DIARY_AGENTSVIEW_SOURCE" "$app_dir/Contents/MacOS/agentsview"
    chmod 755 "$app_dir/Contents/MacOS/agentsview"
    cp "$project_dir/app/AGENTSVIEW-LICENSE.txt" "$app_dir/Contents/Resources/AGENTSVIEW-LICENSE.txt"
fi
cp "$project_dir/assets/Diary.icns" "$app_dir/Contents/Resources/Diary.icns"
sdk_path="$(xcrun --sdk macosx --show-sdk-path)"
find "$project_dir/app" -name '*.swift' -print0 | LC_ALL=C sort -z | xargs -0 \
    swiftc -parse-as-library -O -sdk "$sdk_path" -target "arm64-apple-macosx14.0" \
    -o "$app_dir/Contents/MacOS/Diary"
if [ -n "${DIARY_ENGINE_SOURCE:-}" ]; then
    if [ -d "$DIARY_ENGINE_SOURCE" ]; then
        ditto "$DIARY_ENGINE_SOURCE" "$runtime_dir/engine"
        chmod 755 "$runtime_dir/engine/diary-engine"
    else
        cp "$DIARY_ENGINE_SOURCE" "$app_dir/Contents/MacOS/diary-engine"
        chmod 755 "$app_dir/Contents/MacOS/diary-engine"
    fi
fi
"${PYTHON:-python3}" - "$app_dir/Contents/Info.plist" "$project_dir" "${DIARY_ENGINE_SOURCE:-}" "$(cat "$project_dir/VERSION")" "${DIARY_BUILD_NUMBER:-1}" "$app_dir" "${APPLE_DEVELOPER_IDENTITY:-}" <<'PY'
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile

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
        "LSApplicationCategoryType": "public.app-category.productivity",
        "NSHighResolutionCapable": True,
        "LSMinimumSystemVersion": "14.0",
        "NSDocumentsFolderUsageDescription": "Bitácora saves and reads your Markdown diary entries in the folder you choose.",
        "NSDesktopFolderUsageDescription": "Bitácora saves and reads your Markdown diary entries if you choose a folder on your Desktop.",
        "NSDownloadsFolderUsageDescription": "Bitácora saves and reads your Markdown diary entries if you choose a folder in Downloads.",
        "NSRemovableVolumesUsageDescription": "Bitácora saves and reads your Markdown diary entries if you choose a folder on an external drive.",
        "DiaryProjectPath": "" if sys.argv[3] else sys.argv[2],
    }, file)

MACHO_MAGICS = {
    b"\xfe\xed\xfa\xcf",
    b"\xcf\xfa\xed\xfe",
    b"\xfe\xed\xfa\xce",
    b"\xce\xfa\xed\xfe",
    b"\xca\xfe\xba\xbe",
    b"\xbe\xba\xfe\xca",
    b"\xca\xfe\xba\xbf",
    b"\xbf\xba\xfe\xca",
}

app_dir = Path(sys.argv[6])
identity = sys.argv[7].strip()


def is_macho(path: Path) -> bool:
    if path.is_symlink() or not path.is_file():
        return False
    try:
        with path.open("rb") as handle:
            return handle.read(4) in MACHO_MAGICS
    except OSError:
        return False


def sign(target: Path, *, identifier: str | None = None, entitlements: Path | None = None) -> None:
    cmd = ["codesign", "--force"]
    if identity:
        cmd += ["--options", "runtime", "--timestamp", "--sign", identity]
        if entitlements is not None:
            cmd += ["--entitlements", str(entitlements)]
    else:
        cmd += ["--sign", "-"]
    if identifier:
        cmd += ["--identifier", identifier]
    cmd.append(str(target))
    subprocess.run(cmd, check=True)


main_executable = app_dir / "Contents/MacOS/Diary"
helper_executables = [
    app_dir / "Contents/Resources/DiaryRuntime/engine/diary-engine",
    app_dir / "Contents/MacOS/diary-engine",
    app_dir / "Contents/MacOS/agentsview",
]
helper_set = {path for path in helper_executables if path.exists() and not path.is_symlink()}

frameworks: list[Path] = []
framework_binaries: set[Path] = set()
for root, dirs, _ in os.walk(app_dir, followlinks=False):
    root_path = Path(root)
    for name in list(dirs):
        candidate = root_path / name
        if candidate.is_symlink() or not name.endswith(".framework"):
            continue
        stem = name[: -len(".framework")]
        versions_dir = candidate / "Versions"
        if versions_dir.is_dir() and not versions_dir.is_symlink():
            for ver in sorted(versions_dir.iterdir()):
                if ver.is_dir() and not ver.is_symlink():
                    frameworks.append(ver)
                    framework_binaries.add(ver / stem)
        else:
            frameworks.append(candidate)
            framework_binaries.add(candidate / stem)

nested_machos: list[Path] = []
for root, _, files in os.walk(app_dir, followlinks=False):
    root_path = Path(root)
    if root_path.name == "_CodeSignature":
        continue
    for name in files:
        candidate = root_path / name
        if candidate == main_executable or candidate in helper_set or candidate in framework_binaries:
            continue
        if is_macho(candidate):
            nested_machos.append(candidate)

nested_machos.sort(key=lambda p: (-len(p.parts), str(p)))
frameworks.sort(key=lambda p: (-len(p.parts), str(p)))

with tempfile.TemporaryDirectory() as tmp:
    engine_entitlements = Path(tmp) / "engine.entitlements"
    with engine_entitlements.open("wb") as handle:
        plistlib.dump({
            "com.apple.security.cs.allow-unsigned-executable-memory": True,
            "com.apple.security.cs.disable-library-validation": True,
        }, handle)

    for binary in nested_machos:
        sign(binary)
    for framework in frameworks:
        sign(framework)
    for helper in helper_executables:
        if helper in helper_set:
            is_engine = helper.name == "diary-engine"
            helper_id = "com.diary.app.engine" if is_engine else "com.diary.app.agentsview"
            sign(helper, identifier=helper_id, entitlements=engine_entitlements if is_engine else None)

sign(app_dir, identifier="com.diary.app")
subprocess.run(["codesign", "--verify", "--deep", "--strict", "--verbose=2", str(app_dir)], check=True)
PY
printf 'Built %s\n' "$app_dir"
