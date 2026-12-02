#!/bin/sh
set -eu
project_dir="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
if [ "$(uname -m)" != "arm64" ]; then
    echo "Build Bitácora on Apple silicon in a native arm64 shell." >&2
    exit 2
fi
build_number="${DIARY_BUILD_NUMBER:-1}"
build_dir="${DIARY_BUILD_DIR:-$project_dir/build}"
agentsview_tmp="$(mktemp -d -t diary-agentsview)"
trap 'rm -rf "$agentsview_tmp"' EXIT
if [ -n "${DIARY_AGENTSVIEW_SOURCE:-}" ]; then
    agentsview_binary="$DIARY_AGENTSVIEW_SOURCE"
else
    command -v go >/dev/null 2>&1 || { echo "Go 1.27.4 or later is required to build AgentsView." >&2; exit 1; }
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
APPLE_DEVELOPER_IDENTITY="${APPLE_DEVELOPER_IDENTITY:-}" \
DIARY_BUILD_DIR="$build_dir" \
DIARY_AGENTSVIEW_SOURCE="$agentsview_binary" \
DIARY_BUILD_NUMBER="$build_number" \
    "$project_dir/app/build.sh"

app="$build_dir/Bitácora.app"
staging="$agentsview_tmp/dmg"
mkdir -p "$staging"
ditto "$app" "$staging/Bitácora.app"
ln -s /Applications "$staging/Applications"
dmg="$build_dir/bitacora-macos-arm64.dmg"
rm -f "$dmg"
hdiutil create -volname "Bitácora" -srcfolder "$staging" -ov -format UDZO "$dmg"
if [ -n "${APPLE_DEVELOPER_IDENTITY:-}" ]; then
    codesign --force --timestamp --sign "$APPLE_DEVELOPER_IDENTITY" "$dmg"
fi
if [ -n "${DIARY_NOTARY_PROFILE:-}" ]; then
    xcrun notarytool submit "$dmg" --keychain-profile "$DIARY_NOTARY_PROFILE" --wait
    xcrun stapler staple "$dmg"
    xcrun stapler validate "$dmg"
fi
echo "Created $dmg"
