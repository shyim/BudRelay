#!/bin/bash
# Only the selected edition's secret is available in the Actions signing step.
set -euo pipefail
private_key=${BUDRELAY_ED_KEY:-}
unset BUDRELAY_ED_KEY
cd "$(dirname "$0")/../.."
source scripts/updates/release-config.sh
work=$(mktemp -d "${TMPDIR:-/tmp}/budrelay-sign.XXXXXXXX")
trap 'rm -r "$work"' EXIT
out="build/updates/$edition"
mkdir "$work/archives"
cp "$out/$filename.zip" "$work/archives/"
[[ -s "$out/$filename.pkg" ]]
bash scripts/updates/fetch-sparkle.sh "$work"
sparkle() {
    local tool=$1
    shift
    if [[ -n $private_key ]]; then
        printf '%s\n' "$private_key" | "$work/sparkle/bin/$tool" --ed-key-file - "$@"
    elif [[ ${BUDRELAY_USE_KEYCHAIN:-} == 1 && -z ${CI:-} ]]; then
        "$work/sparkle/bin/$tool" --account "de.shyim.BudRelay.$edition" "$@"
    else
        echo "Missing Sparkle signing key for $edition" >&2
        exit 1
    fi
}
url="$base/download/$tag/"
sparkle generate_appcast --download-url-prefix "$url" --maximum-deltas 0 \
    -o "$work/$feed" "$work/archives"
sparkle sign_update --verify "$work/$feed"
swift scripts/updates/verify.swift "$work/$feed" "$out/$filename.zip" "$url$filename.zip"
mv "$work/$feed" "$out/$feed"
(cd "$out" && shasum -a 256 "$filename.pkg" "$filename.zip" "$feed" > "SHA256SUMS-$edition")
