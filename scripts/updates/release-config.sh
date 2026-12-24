#!/bin/bash
# Sourced from the repository root with edition and release tag as arguments.
# shellcheck disable=SC2034
set -euo pipefail
edition=${1:?Expected standard or ldac}
tag=${2:?Expected a version tag like v1.2.3}
case "$edition" in
    standard) variant=Release; prefix=BudRelay; argument="" ;;
    ldac) variant=LDAC; prefix=BudRelay-LDAC; argument=ldac ;;
    *) echo "Unknown edition" >&2; exit 1 ;;
esac
# Stable, ordered build numbers, including when retrying a failed release.
if [[ ! $tag =~ ^v(0|[1-9][0-9]{0,3})\.(0|[1-9][0-9]?)\.(0|[1-9][0-9]?)$ ]]; then
    echo "Use vMAJOR.MINOR.PATCH with at most four, two and two digits" >&2
    exit 1
fi
build=$((BASH_REMATCH[1] * 10000 + BASH_REMATCH[2] * 100 + BASH_REMATCH[3]))
(( build > 0 )) || { echo "Build number must be positive" >&2; exit 1; }
repo=${GITHUB_REPOSITORY:-shyim/BudRelay}
[[ $repo =~ ^[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+$ ]] || exit 1
base="https://github.com/$repo/releases"
feed="appcast-$edition.xml"
filename="$prefix-${tag#v}-$build"
key=$(cat "scripts/updates/$edition.pub")
[[ $key =~ ^[A-Za-z0-9+/]{43}=$ ]] || { echo "Invalid public key" >&2; exit 1; }
if cmp -s scripts/updates/{standard,ldac}.pub; then
    echo "Each edition needs its own signing key" >&2
    exit 1
fi
export BUDRELAY_VERSION="${tag#v}" BUDRELAY_BUILD_NUMBER="$build"
export BUDRELAY_UPDATE_FEED="$base/latest/download/$feed" BUDRELAY_UPDATE_KEY="$key"
