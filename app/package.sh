#!/bin/sh
set -eu
project_dir="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
python="${PYTHON:-python3}"
architecture="${DIARY_ARCH:-$(uname -m)}"
build_number="${DIARY_BUILD_NUMBER:-1}"
case "$architecture" in arm64|x86_64) ;; *) echo "Unsupported Mac architecture: $architecture" >&2; exit 2 ;; esac
agentsview_tmp="$(mktemp -d -t diary-agentsview)"
trap 'rm -rf "$agentsview_tmp"' EXIT
if [ -n "${DIARY_AGENTSVIEW_SOURCE:-}" ]; then
    agentsview_binary="$DIARY_AGENTSVIEW_SOURCE"
else
    command -v go >/dev/null 2>&1 || { echo "Go 1.27.4 or later is required to build AgentsView." >&2; exit 1; }
    go_version="$(go env GOVERSION)"
    if ! "$python" - "$go_version" <<'PY'
import re
import sys

match = re.search(r"go(\d+)\.(\d+)(?:\.(\d+))?", sys.argv[1])
version = tuple(map(int, match.groups(default="0"))) if match else (0, 0, 0)
raise SystemExit(version < (1, 27, 4))
PY
    then
        echo "Go 1.27.4 or later is required; found $go_version." >&2
        exit 1
    fi
    source_dir="$agentsview_tmp/source"
    git clone --quiet --depth 1 --branch v0.48.0 https://github.com/kenn-io/agentsview.git "$source_dir"
    commit="$(git -C "$source_dir" rev-parse HEAD)"
    test "$commit" = 14ab8dd347ec341f15ba0cf8ae519ee198d61557 || { echo "Unexpected AgentsView source revision." >&2; exit 1; }
    git -C "$source_dir" apply "$project_dir/app/agentsview-completion-gate.patch"
    agentsview_binary="$agentsview_tmp/agentsview"
    (
        cd "$source_dir"
        go run ./internal/pricing/cmd/litellm-snapshot -restore
        MACOSX_DEPLOYMENT_TARGET=14.0 CGO_ENABLED=1 go build -tags fts5 -trimpath -ldflags '-s -w -X main.version=v0.48.0-diary.1 -X main.commit=14ab8dd' -o "$agentsview_binary" ./cmd/agentsview
    )
fi
test -x "$agentsview_binary"
if ! "$python" -m PyInstaller --version >/dev/null 2>&1; then
    echo "PyInstaller is required. Install it with: python3 -m pip install 'pyinstaller>=6,<7'." >&2
    exit 1
fi
engine_dir="$project_dir/build/engine-dist"
rm -rf "$engine_dir" "$project_dir/build/engine-work"
"$python" -m PyInstaller \
    --noconfirm --clean --onefile \
    --name diary-engine \
    --target-architecture "$architecture" \
    --distpath "$engine_dir" \
    --workpath "$project_dir/build/engine-work" \
    --specpath "$project_dir/build/engine-spec" \
    --add-data "$project_dir/INSTRUCTIONS.md:." \
    "$project_dir/tools/run_diary.py"
DIARY_ARCH="$architecture" \
DIARY_ENGINE_SOURCE="$engine_dir/diary-engine" \
DIARY_AGENTSVIEW_SOURCE="$agentsview_binary" \
DIARY_BUILD_NUMBER="$build_number" \
    "$project_dir/app/build.sh"

if [ -n "${APPLE_DEVELOPER_IDENTITY:-}" ]; then
    codesign --force --deep --options runtime --timestamp \
        --sign "$APPLE_DEVELOPER_IDENTITY" "$project_dir/build/Bitácora.app"
    codesign --verify --deep --strict --verbose=2 "$project_dir/build/Bitácora.app"
fi

staging="$project_dir/build/dmg-staging"
rm -rf "$staging"
mkdir -p "$staging"
cp -R "$project_dir/build/Bitácora.app" "$staging/Bitácora.app"
ln -s /Applications "$staging/Applications"
dmg="$project_dir/build/bitacora-macos-$architecture.dmg"
rm -f "$dmg"
hdiutil create -volname Bitácora -srcfolder "$staging" -ov -format UDZO "$dmg" >/dev/null
if [ -n "${APPLE_DEVELOPER_IDENTITY:-}" ]; then
    codesign --force --timestamp --sign "$APPLE_DEVELOPER_IDENTITY" "$dmg"
fi
if [ -n "${DIARY_NOTARY_PROFILE:-}" ]; then
    xcrun notarytool submit "$dmg" --keychain-profile "$DIARY_NOTARY_PROFILE" --wait
    xcrun stapler staple "$dmg"
    xcrun stapler validate "$dmg"
fi
echo "Created $dmg"
