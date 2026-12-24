#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

stage=$(mktemp -d "${TMPDIR:-/tmp}/budrelay.XXXXXXXX")
trap 'rm -r "$stage"' EXIT
if [[ ${1:-} == test ]]; then
    sources=(
        DeviceProfile.swift GenericBluetooth.swift SonyCapabilities.swift Discovery.swift Batteries.swift Charging.swift BatteryWidgetMessage.swift DeviceHistory.swift
        ConnectionHistory.swift ResponsivenessMonitor.swift EarbudConnection.swift Playback.swift
        AutomaticSwitching.swift AdaptiveProfiles.swift BluetoothAudio.swift SonyProtocol.swift SonyTouch.swift
        EarbudSettings.swift SoundTuning.swift LDAC.swift GlobalShortcuts.swift LoginItem.swift RFCOMMWriter.swift
        SonyChannel.swift FastPairStream.swift LocatorTone.swift SonyMultipoint.swift SonyPlayback.swift SonyControls.swift
    )
    swiftc -warnings-as-errors "${sources[@]/#/BudRelay/}" Tests/*.swift -o "$stage/tests"
    "$stage/tests"
    exit
fi

# Keep optional updater metadata and signing changes out of the source tree.
mkdir "$stage/BudRelay.xcodeproj"
cp BudRelay.xcodeproj/project.pbxproj "$stage/BudRelay.xcodeproj/"
cp -R BudRelay "$stage/"
cp LICENSE "$stage/BudRelay/LICENSE.txt"
identity=${BUDRELAY_SIGN_IDENTITY:--}
destination=build/Release
conditions=""
if [[ ${1:-} == ldac ]]; then
    destination=build/LDAC
    conditions=BUDRELAY_LDAC
fi
frameworks=""
if [[ -n ${BUDRELAY_UPDATE_FEED:-} || -n ${BUDRELAY_UPDATE_KEY:-} ]]; then
    bash scripts/prepare-updates.sh "$stage"
    conditions="$conditions BUDRELAY_UPDATES"
    frameworks="$stage/sparkle/Sparkle.xcframework/macos-arm64_x86_64"
fi

xcodebuild -quiet -project "$stage/BudRelay.xcodeproj" -scheme BudRelay -configuration Release \
    -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$stage/DerivedData" \
    SWIFT_ACTIVE_COMPILATION_CONDITIONS="$conditions" \
    DEVELOPMENT_TEAM= CODE_SIGN_STYLE=Manual \
    FRAMEWORK_SEARCH_PATHS="$frameworks" CURRENT_PROJECT_VERSION="${BUDRELAY_BUILD_NUMBER:-1}" \
    MARKETING_VERSION="${BUDRELAY_VERSION:-1.0}" CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
    CODE_SIGN_IDENTITY=- ONLY_ACTIVE_ARCH=YES build

app="$stage/DerivedData/Build/Products/Release/BudRelay.app"
codesign --verify --strict --deep "$app"
if [[ ${1:-} == ldac ]]; then
    bash scripts/embed-ldac.sh "$stage" "$app"
fi
bash scripts/embed-widget.sh "$app"
entitlements="$stage/BudRelay/BudRelay.entitlements"
sign=(codesign --force --options runtime --sign "$identity" --entitlements "$entitlements")
if [[ -n $frameworks ]]; then
    bash scripts/embed-updates.sh "$stage" "$app"
    if [[ $identity == - ]]; then
        constraint="$stage/library.plist"
        bash scripts/updates/constrain-library.sh "$app/Contents/Frameworks/Sparkle.framework" "$constraint" "$entitlements"
        sign+=(--library-constraint "$constraint" --enforce-constraint-validity)
    fi
fi
"${sign[@]}" "$app"
codesign --verify --strict --deep "$app"
mkdir -p "$destination"
# ditto merges bundles and can leave behind a previously embedded framework.
# Stage a complete replacement before moving the previous build aside.
next=$(mktemp -d "$destination/.new.XXXXXXXX")
ditto "$app" "$next/BudRelay.app"
codesign --verify --strict --deep "$next/BudRelay.app"
if [[ -d "$destination/BudRelay.app" ]]; then
    mv "$destination/BudRelay.app" "$next/previous.app"
fi
if ! mv "$next/BudRelay.app" "$destination/BudRelay.app"; then
    if [[ -d "$next/previous.app" ]]; then mv "$next/previous.app" "$destination/BudRelay.app"; fi
    exit 1
fi
rm -r "$next"
codesign --verify --strict --deep "$destination/BudRelay.app"
echo "Built $PWD/$destination/BudRelay.app"
