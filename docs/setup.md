[BudRelay](../README.md)

# Set up and reconnect your earbuds

## Discover and pair

Ordinary Bluetooth headphones may never appear in the Fast Pair scan. Pair them directly in **System Settings → Bluetooth** and choose them under **Sound → Output**. For supported A2DP headphones, BudRelay can [show the battery and signal strength](batteries.md#bluetooth-headphones).

1. Grant Bluetooth access. To get discovery notifications, turn them on in **BudRelay → Settings**.
2. Put your headphones in pairing mode. BudRelay scans for 30 seconds on launch. Choose **Scan** in the device list to scan again.
3. Choose **Pair in Settings**, then connect the headphones in macOS Bluetooth settings.
4. Select them as your Mac’s sound output. BudRelay opens **Audio Controls** for the active Bluetooth output, even after it stops advertising.

If your earbuds are already paired, select them in **System Settings → Sound → Output**. They can appear in Audio Controls even when a scan finds nothing. Scanning depends on a nearby advertisement.

Open **Device Info → Overview** to see the model reported by a connected Sony device and its protocol. A Bluetooth display name alone cannot enable extra controls. Check [compatibility](../README.md#compatibility) if an option is missing.

## Reconnect your earbuds

After using compatible headphones for Mac audio, click the BudRelay menu bar icon or open **Audio Devices** (⌘2). **Use This Mac** connects the saved pair and selects it as Mac audio. On the WF-1000XM6 it also checks the Sony playback source. With two devices connected, it can move playback away from your phone. It never presses Play. The Device menu has the same command (⇧⌥⌘M). When the phone has playback, you can also choose **Use This Mac** directly under Connected Devices.

For a standard Bluetooth headset, choose **Reconnect** or **Use for Audio** directly. BudRelay selects the Mac output and leaves playback alone. Wake recovery works without a case signal.

On models with playback switching, the arrow next to **Use This Mac** offers **Reconnect** or **Use for Audio** to restore Mac audio without switching sources. **Cancel** stops a pending attempt. If the earbuds are already the output, **More → Refresh Device Connection** reopens the control channel without moving audio.

**Settings → Switching → Reconnect after wake or case opening** is on by default. Once the earbuds have been the output during this run, BudRelay watches for a Mac wake or a matching case advertisement. If the earbuds went offline and macOS fell back to its speakers, BudRelay makes a bounded attempt to restore the same paired device. A name match can trigger a check. BudRelay verifies the saved device identity before connecting. Choosing a different output stops recovery. This setting is independent of multipoint switching and battery cards. Case detection depends on a named Fast Pair display request. BudRelay also checks for the original output reappearing or Bluetooth becoming available after the Mac fell back to its speakers.

Enable **Settings → Switching → Remember preferred earbuds across restarts** to remember the last pair used for Mac audio. BudRelay saves its existing device profile identifier. When Bluetooth is ready on the next launch, BudRelay watches for that exact pair. It can restore a connected or newly available pair only while the built-in output is idle. Case opening and wake recovery must also be enabled. Choosing a different output or canceling a reconnect pauses recovery for your preferred pair across launches. Select the pair again or choose **Resume Reconnecting** in Switching settings.

The native reconnect waits up to about 12 seconds and can retry once if the first request finishes without a Bluetooth link. **Device Info → History** distinguishes an unreachable pair, a connected pair without a Mac audio output, an output selection failure and an unconfirmed source switch. BudRelay never retries a playback switch automatically. Expand a problem in **Device Info → History** for its explanation and available actions, such as opening Bluetooth Settings, reconnecting Sony controls or refreshing the device list. The actions check the current connection before making changes.

Both builds can select the normal Bluetooth output. With the LDAC-capable build, a bundled helper can also request the normal audio profile when the earbuds are offline. This does not start LDAC. The regular build asks macOS to open the Bluetooth link and waits for an audio output. If no output appears, use **Bluetooth Settings** to finish connecting.

## Find My Earbuds

Select **Device → Find My Earbuds…** or use the menu bar. Remove both earbuds from your ears first. Choose Left, Both or Right, then confirm **Play Sound**. Use **Stop Sound** to end it early. The sound stops after five seconds.

The finder works locally with nearby, connected earbuds. It checks [Fast Pair active components](https://developers.google.com/nearby/fast-pair/specifications/extensions/deviceinformation) before offering a [device ring](https://developers.google.com/nearby/fast-pair/specifications/extensions/deviceaction). If the earbuds don't respond, BudRelay offers a stereo tone through the selected Mac output at the current volume. Mono audio can play the tone in both earbuds. A separate confirmation is needed to try again after an unacknowledged ring. Active status alone can't tell whether an earbud is in your ear.

## Troubleshooting

- **Device Not Showing Up**
  - Ensure your device is in pairing mode
  - Make sure Bluetooth is enabled on your Mac
  - Restart the BudRelay app

- **Connection Failed**
  - Check **Device Info → Overview** (⌘5). If Mac Audio is selected, try **Device → Refresh Device Connection**.
  - If audio is unavailable, open the case and choose **Use This Mac** or its **Reconnect** menu item. Use Bluetooth Settings if needed.
  - Check **Device Info → History** for the last output change or control error.

- **No Sound**
  - Check system sound settings
  - Choose your headphones as the output device in macOS Sound settings
  - Try disconnecting and reconnecting the device

## Collect diagnostics

Open **Device Info → History → Copy Log** to save a local record of a connection problem. Include the macOS version, earbud firmware and whether you were using Mac Bluetooth or LDAC when reporting a problem. Review the log before sharing it.

For details on how BudRelay records stalls and Bluetooth errors, see [Device Info](batteries.md#device-info).
