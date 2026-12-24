[BudRelay](../README.md)

# Build and package BudRelay

## Local development

Install Xcode and use macOS 15.4 or later. From the checkout, run

```bash
./build.sh test
./build.sh
open build/Release/BudRelay.app
```

Open `BudRelay.xcodeproj` to work on the Mac app. The build script works in a temporary copy of the project, embeds the battery widget and signs the app locally. The tests use recorded advertisement and control data and need no hardware.

BudRelay uses its own sandbox (`de.shyim.BudRelay`). On first launch, grant Bluetooth access and set up any preferences, login items, widgets and Shortcuts you want to use. Quit any previous earbud control app before connecting so only one app opens the Sony control channel.

## Local installers

After building, run `bash scripts/package-app.sh` for the regular app or `bash scripts/package-app.sh ldac` for the LDAC build. The script verifies the existing app, creates a versioned installer beside it, unpacks the result and verifies the embedded app again. Both variants install `/Applications/BudRelay.app`. Choose one variant and quit the running app before installing. The LDAC driver remains a separate setup step under **Settings → Audio**.

By default the installer is unsigned and intended for local testing. Set `BUDRELAY_INSTALLER_IDENTITY` to an installed Developer ID Installer identity for package signing. The application signing identity is separate. Packaging leaves the app, driver, audio settings and update feed unchanged.

## Signing and optional updates

By default both builds use ad-hoc signatures. macOS can ask for Bluetooth permission again after replacement. If Audio Controls shows **Waiting for Bluetooth permission**, choose **Allow** in the macOS prompt. You can also check **System Settings → Privacy & Security → Bluetooth**. To keep a consistent code identity across releases, set `BUDRELAY_SIGN_IDENTITY` to an installed Apple code-signing identity. The app, widget and LDAC helper use the same identity. Keep the bundle identifier and signing team consistent. Privacy permissions remain under macOS control.

Only builds configured with both `BUDRELAY_UPDATE_FEED` (an HTTPS Sparkle appcast URL) and `BUDRELAY_UPDATE_KEY` (the Base64 Ed25519 **public** key) include an updater. The script verifies Sparkle 2.11.1 against the archive checksum in [Sparkle’s package manifest](https://github.com/sparkle-project/Sparkle/blob/2.11.1/Package.swift) and embeds its [sandbox services](https://sparkle-project.org/documentation/sandboxing/). Use different feeds for the regular and LDAC builds. Set `BUDRELAY_VERSION` and a strictly increasing `BUDRELAY_BUILD_NUMBER` for each release. Sign, notarize and publish each app and its signed update archive using the [Sparkle distribution guide](https://sparkle-project.org/documentation/). The build does not publish anything or sign the optional driver installer.

In builds with a feed, choose **BudRelay → Check for Updates…** for a manual check. Automatic checks and installation on quit are opt-in under **Settings → General**. Turn off LDAC before updating.

## Protocol references

For ordinary Bluetooth audio, the adapter matches the selected Core Audio output to an already paired device and checks the A2DP Audio Sink service. Battery reads use optional IOBluetooth properties on a worker queue. If a Sony or Fast Pair service appears after the initial probe, its profile takes priority.

Discovery uses [Google Fast Pair service data](https://developers.google.com/nearby/fast-pair/specifications/service/provider). Sony controls use [MDR v2 over RFCOMM](https://github.com/Omega-Destroyer/PairFree/blob/main/docs/sony/PROTOCOL.md).
The [MDR v2 peripheral protocol](https://github.com/mos9527/SonyHeadphonesClient/blob/6d6296ad48e02d58a9d1eb65a6f546a3a8069824/libmdr/include/mdr/Generated/ProtocolV2T2.hpp) describes the connected device list and source selection messages.

## Device support

The active Core Audio output must match the full address of a paired, connected device. `DeviceManager` looks up cached RFCOMM service records on a worker after Bluetooth is ready. The route identity stays separate from the discovered services. Late replies for another output are discarded.

- Register a vendor in [DeviceProfile.swift](../BudRelay/DeviceProfile.swift) using `DeviceAdapter`. Provide its service UUID, optional advertisement labels and a dedicated protocol implementation. Keep the [Fast Pair Message Stream](https://developers.google.com/nearby/fast-pair/specifications/extensions/deviceinformation) available independently.
- For Sony, [SonyCapabilities.swift](../BudRelay/SonyCapabilities.swift) checks the protocol reply, model, table flags and function revisions. An unknown model stays read-only. New profiles can reuse ANC function `6D` revision `0B` and preset function `57` revision `13` only when the replies match the parsers. The [MDR table 1 definitions](https://github.com/mos9527/SonyHeadphonesClient/blob/6d6296ad48e02d58a9d1eb65a6f546a3a8069824/libmdr/include/mdr/Generated/ProtocolV2T1.hpp) describe the battery and sound layouts.
- Add synthetic tests to [DeviceProfileTests.swift](../Tests/DeviceProfileTests.swift) for matching, missing and conflicting reports. Check unsolicited notifications and attempted writes. Document physical-device results separately from simulated compatibility.

## Continuous integration

[CI](../.github/workflows/ci.yml) runs on pull requests, pushes to `main` and manual dispatches. The test job uses the offline suite. Two Apple silicon macOS jobs build and package the standard and LDAC variants independently. Neither installer runs during CI. The LDAC job uses Rust and Cargo and fetches the pinned btpipe and libldac sources.

To check changes to the workflows locally, run `actionlint .github/workflows/*.yml` and `shellcheck -S warning build.sh scripts/*.sh`. The macOS build and package commands are in [Contributing](../CONTRIBUTING.md).

## Draft a release

1. Check that the intended commit passed CI. Test the standard app with hardware and review [CHANGELOG.md](../CHANGELOG.md). Record the version and release date when preparing a release.
2. Push a tag in the form `v1.2.3` to the project's GitHub repository. The [release workflow](../.github/workflows/release.yml) rejects other version formats, uses the tag without `v` for the app version and uses the workflow run number for the build number.
3. Review the draft. It includes an unsigned standard Apple silicon installer and `SHA256SUMS`. The workflow checks the checksum before creating the draft. It does not publish, attach the LDAC variant, sign with Developer ID, notarize or update a Sparkle feed.
4. Before public distribution, replace the draft installer with a signed, notarized build from the same commit. Check its app and widget versions, regenerate the checksum for the final installer and replace the draft checksum too. Verify both files together with `shasum -a 256 -c SHA256SUMS`. Update the release notes to match the assets and publish manually when ready.

The build jobs have read-only repository access. Only the isolated draft job can write releases. It downloads the standard installer artifact without checking out or running project code.
