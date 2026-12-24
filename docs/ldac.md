[BudRelay](../README.md)

# Experimental LDAC playback

> [!WARNING]
> This optional build uses private Bluetooth APIs and a system audio driver. Pause media and lower the volume before changing routes. Sound may briefly play through the Mac speakers. Use the [standard build](../README.md#quick-start) for normal Bluetooth playback.

## Build and set up

The normal build reports the codec chosen by the earbuds. For a local LDAC experiment on Apple silicon, use Xcode, Git, `jq` and a current Rust toolchain with Cargo. The build uses `jq` to read the helper and driver locations from Cargo.

Run `./build.sh ldac` to build `build/LDAC/BudRelay.app` separately. This downloads and builds a pinned [btpipe revision](https://github.com/situ2001/btpipe/tree/d1aea009af3a49b455b126db575cddb568ec0d86), its AOSP libldac submodule and locked dependencies. Building leaves system audio alone.

1. Quit the regular BudRelay app and open `build/LDAC/BudRelay.app`. In **BudRelay → Settings → Audio**, check **LDAC Playback**. If the driver is missing, choose **Open Installer…**. The locally built, unsigned installer requires administrator approval and adds `/Library/Audio/Plug-Ins/HAL/BTPipeOutput.driver`. Restart the Mac or Core Audio to load it. The virtual output appears only during an active session.
2. Select the earbuds as your Mac’s sound output, pause media and lower the volume. In **Device → Earbud Settings → General** (⌘6), set **Connection Priority** to **Sound Quality**. You can also set the priority in Sony Sound Connect. The [WF-1000XM6 supports LDAC over Classic Audio](https://helpguide.sony.net/mdr/2985/v1/en/contents/F055_Supported_codecs.html).
3. Turn on **LDAC** in Audio Controls or the menu bar. BudRelay hands the Bluetooth connection to btpipe and requests **btpipe Output** as the default. Once connected, start music on your Mac. The helper encodes audio locally at 48 kHz. While streaming, the switch shows measured payload bitrate. Audio Controls also shows the adaptive encoder target and peak time spent submitting a packet. BudRelay labels samples below 20 ms **Steady**, below 100 ms **Delayed**, and higher values **Stalling**. These are timing estimates. They don’t measure signal strength or packet loss. Samples expire after four seconds.
4. Close the window or dismiss the menu at any time. Playback continues while BudRelay runs. Adjust volume using the keyboard, Control Center, the menu bar or Audio Controls. **Earbud volume** indicates hardware synchronization over AVRCP. **Software volume** applies gain in the virtual driver.
5. Pause music before turning off **LDAC**. Sound can briefly return to the speakers. BudRelay shows **Restoring Bluetooth…** while it reconnects the same earbuds and selects their normal Mac audio output. If the earbuds are unavailable, reconnect them in Bluetooth Settings. Changing to a different output, disabling Bluetooth or quitting BudRelay stops LDAC without requesting a reconnect. LDAC starts off by default.

## Playback and recovery

**Settings → Audio** remembers preferences for each pair. Choose **LDAC**, then enable **Start LDAC on connection** to request it when the Mac selects those earbuds. BudRelay checks Sound Quality, active source, Mac audio clients and playback before starting. It skips busy devices and leaves an explicit switch back to native Bluetooth in place.

**Repeated stalls** means at least three consecutive one-second reports each contained a packet submission of 100 ms or longer. This can indicate audible interruptions. Pausing, a healthy report or a gap resets the count. **Return to Bluetooth after repeated stalls** is off by default. Enable it to stop LDAC and reconnect the same earbuds over normal Bluetooth when delays persist and the Mac microphone is idle. Sound may briefly play through the speakers.

If the helper exits unexpectedly, the virtual output disappears or a connection takes longer than 25 seconds, BudRelay tries to restore normal Bluetooth. Waiting for music has no timeout. Choosing another available output or turning Bluetooth off cancels the handoff. After a failure, dismiss the message to allow future automatic starts or start LDAC manually when ready.

## App preferences and calls

**App Preferences** lets you choose **Mac Bluetooth** or **LDAC** for individual apps. Rules are saved per earbud pair and use the app’s bundle identifier. Bringing a listed app to the front requests its setting for the whole Mac after a short delay. Unlisted apps leave the route alone. The foreground rule also takes precedence on connection. BudRelay skips busy playback and avoids immediately restarting LDAC after you turn it off.

**Return to Bluetooth for calls** is optional. BudRelay can switch back if Sony reports a call or the same Mac audio process uses input and output for two consecutive checks. It reads process activity flags without recording sound. Recording or conferencing apps can trigger a return. Calls on a phone or apps with separate input and output processes can go undetected during LDAC. Expect a brief interruption and possible speaker output during restoration.

Enable **Restore LDAC after calls** to try returning to the interrupted LDAC session after five quiet checks. BudRelay rechecks playback, the active source and the selected output before starting. A foreground rule for Mac Bluetooth takes priority. Choose **Stay on Bluetooth** during the wait to cancel. No media is started.

## Return to normal Bluetooth

To return to the regular build, quit the experiment and launch `build/Release/BudRelay.app`. To remove the driver, quit any app using btpipe, remove only `BTPipeOutput.driver` from the HAL folder with administrator approval and restart.

## Limitations and distribution

The helper uses [private CoreBluetooth APIs](https://github.com/situ2001/btpipe/blob/d1aea009af3a49b455b126db575cddb568ec0d86/src/bluetooth/classic/spi.rs) that may change with macOS. Taking over the Bluetooth connection can interrupt calls or multipoint playback. BudRelay suspends automatic switching and Sony controls during the session. The virtual output is shared system-wide, so only route audio there when you trust the local software using it. This build is for local testing. Review the [libldac certification notice](https://android.googlesource.com/platform/external/libldac/+/eeee1a3f5f8df1282e3a6d297085885fd886737b/NOTICE) before distributing a product.

The bundled libldac notice calls for certification for product use. Check [Sony’s LDAC information](https://www.sony.net/Products/LDAC/aosp/) before distributing an LDAC product. The draft release workflow builds both editions. Review the LDAC distribution terms before publishing any experimental LDAC assets. The LDAC update feed replaces the app and its bundled installer. Updating the system audio driver remains a separate action.
