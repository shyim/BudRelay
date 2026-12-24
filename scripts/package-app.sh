#!/bin/bash
# Package the existing build. This does not install the app or the HAL driver.
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
    "") variant=Release; name=BudRelay ;;
    ldac) variant=LDAC; name=BudRelay-LDAC ;;
    *) echo "Usage: bash scripts/package-app.sh [ldac]" >&2; exit 2 ;;
esac
app="build/$variant/BudRelay.app"
info="$app/Contents/Info.plist"
codesign --verify --strict --deep "$app"
identifier=$(plutil -extract CFBundleIdentifier raw "$info")
version=$(plutil -extract CFBundleShortVersionString raw "$info")
build=$(plutil -extract CFBundleVersion raw "$info")
[[ $identifier == de.shyim.BudRelay && $version =~ ^[0-9]+(\.[0-9]+)*$ && $build =~ ^[0-9]+$ ]] || {
    echo "Unexpected bundle identifier, version or build number." >&2
    exit 1
}
if [[ $variant == LDAC ]]; then
    [[ -x "$app/Contents/MacOS/btpipe" && -f "$app/Contents/Resources/LDAC/BTPipeOutput.pkg" ]]
else
    [[ ! -e "$app/Contents/MacOS/btpipe" ]]
fi

directory="build/$variant"
stage=$(mktemp -d "$directory/.package.XXXXXXXX")
trap 'rm -r "$stage"' EXIT
mkdir "$stage/root"
ditto "$app" "$stage/root/BudRelay.app"
pkgbuild --analyze --root "$stage/root" "$stage/components.plist"
# Never relocate an install to a checkout or an archived app with the same ID.
plutil -replace 0.BundleIsRelocatable -bool NO "$stage/components.plist"
args=(--root "$stage/root" --component-plist "$stage/components.plist" --install-location /Applications
      --identifier "$identifier.app" --version "$build" --ownership recommended)
if [[ -n ${BUDRELAY_INSTALLER_IDENTITY:-} ]]; then
    args+=(--sign "$BUDRELAY_INSTALLER_IDENTITY")
else
    echo "No installer identity configured. Creating an unsigned local installer." >&2
fi
file="$name-$version-$build.pkg"
pkgbuild "${args[@]}" "$stage/$file"
pkgutil --expand-full "$stage/$file" "$stage/expanded"
payload="$stage/expanded/Payload/BudRelay.app"
codesign --verify --deep --strict "$payload"
cmp "$app/Contents/MacOS/BudRelay" "$payload/Contents/MacOS/BudRelay"
cmp LICENSE "$payload/Contents/Resources/LICENSE.txt"
cmp BudRelay/ThirdPartyNotices.txt "$payload/Contents/Resources/ThirdPartyNotices.txt"
if [[ $variant == LDAC ]]; then
    for notice in btpipe-LICENSE libldac-LICENSE libldac-NOTICE; do
        test -s "$payload/Contents/Resources/LDAC/$notice"
    done
fi
if [[ -n ${BUDRELAY_INSTALLER_IDENTITY:-} ]]; then
    pkgutil --check-signature "$stage/$file"
fi
mv "$stage/$file" "$directory/$file"
echo "Packaged $PWD/$directory/$file"
