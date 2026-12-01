#!/bin/bash
set -euo pipefail

root=$(cd -- "$(dirname -- "$0")" && pwd)
name='BB Creator Micro 2 Pro Bridge'
output=${1:-"$root/build/$name.app"}
bundle_id=${BB_BRIDGE_BUNDLE_ID:-local.bb-creator-micro-2-pro-bridge}
sign_identity=${BB_BRIDGE_SIGN_IDENTITY:--}
architecture=$(uname -m)

if [[ -e "$output" ]]; then
    printf 'Build destination already exists: %s\n' "$output" >&2
    exit 1
fi

staging=$(mktemp -d "${TMPDIR:-/tmp}/bb-creator-micro.XXXXXX")
trap 'rm -rf -- "$staging"' EXIT
app="$staging/$name.app"
mkdir -p "$app/Contents/MacOS"
cp "$root/Resources/Info.plist" "$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "$bundle_id" "$app/Contents/Info.plist"
xcrun swiftc -target "$architecture-apple-macos13.0" -O \
    -module-cache-path "$staging/swift-cache" \
    -o "$app/Contents/MacOS/$name" "$root"/Sources/*.swift
codesign --force --sign "$sign_identity" --identifier "$bundle_id" "$app"
codesign --verify --strict "$app"
mkdir -p "$(dirname -- "$output")"
ditto "$app" "$output"
printf '%s\n' "$output"
