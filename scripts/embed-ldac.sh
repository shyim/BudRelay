#!/bin/bash
# Called only by ./build.sh ldac. Build from source and inherit BudRelay's sandbox.
set -euo pipefail
stage=$1
app=$2
source_dir="$stage/btpipe"
# Pin both the helper's JSON worker protocol and its libldac submodule.
revision=d1aea009af3a49b455b126db575cddb568ec0d86
git init --quiet "$source_dir"
git -C "$source_dir" fetch --quiet --depth=1 --no-tags https://github.com/situ2001/btpipe.git "$revision"
git -C "$source_dir" checkout --quiet --detach "$revision"
git -C "$source_dir" submodule update --init --depth 1 -- vendor/libldac
git -C "$source_dir" apply "$PWD/scripts/btpipe-native.patch"

# Cargo 1.100 changed the layout of build script directories. Ask Cargo for
# this package's outputs so stale files or other crates cannot supply the driver.
package_id=$(cd "$source_dir" && cargo pkgid --locked)
messages="$stage/btpipe-build.jsonl"
(cd "$source_dir" && cargo build --locked --release --quiet --message-format=json-render-diagnostics) > "$messages"
executable=$(jq -er --arg id "$package_id" '
    select(.package_id == $id and .reason == "compiler-artifact" and .target.name == "btpipe") | .executable
' "$messages")
driver_out=$(jq -er --arg id "$package_id" '
    select(.package_id == $id and .reason == "build-script-executed") | .out_dir
' "$messages")
archive="$driver_out/BTPipeOutput.driver.zip"
if [[ ! -x "$executable" || ! -f "$archive" ]]; then
    echo "Missing btpipe executable or driver archive in Cargo outputs." >&2
    exit 1
fi

helper="$app/Contents/MacOS/btpipe"
cp "$executable" "$helper"
inherit="$stage/inherit.plist"
plutil -create xml1 "$inherit"
plutil -insert 'com\.apple\.security\.app-sandbox' -bool YES "$inherit"
plutil -insert 'com\.apple\.security\.inherit' -bool YES "$inherit"
codesign --force --sign "${BUDRELAY_SIGN_IDENTITY:--}" --options runtime --identifier de.shyim.BudRelay.btpipe --entitlements "$inherit" "$helper"

notices="$app/Contents/Resources/LDAC"
mkdir -p "$notices"
cp "$source_dir/LICENSE" "$notices/btpipe-LICENSE"
cp "$source_dir/vendor/libldac/LICENSE" "$notices/libldac-LICENSE"
cp "$source_dir/vendor/libldac/NOTICE" "$notices/libldac-NOTICE"

# Use the exact driver produced by this build. The package only places the
# plug-in on disk. No privileged scripts or automatic Core Audio restarts.
driver_root="$stage/hal"
mkdir "$driver_root"
ditto -x -k "$archive" "$driver_root"
codesign --verify --strict --deep "$driver_root/BTPipeOutput.driver"
pkgbuild --root "$driver_root" --install-location /Library/Audio/Plug-Ins/HAL \
    --identifier de.shyim.BudRelay.btpipe-output --version 0.3.0 \
    --ownership recommended "$notices/BTPipeOutput.pkg"
codesign --force --sign - --preserve-metadata=entitlements,flags "$app"
codesign --verify --strict --deep "$app"
