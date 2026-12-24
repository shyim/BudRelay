[BudRelay](../README.md)

# Switch between a Mac and a phone

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="images/menu-dark.png">
  <img align="right" width="242" alt="Sound menu with This Mac checked and Phone available under Connected Devices" src="images/menu-light.png">
</picture>

## Choose the playback device

1. Turn on **Earbud Settings → General → Multipoint** or choose **Enable Multipoint…** under Connected Devices. To return to a single connection use the same setting or **Connected Devices → ••• → Turn Off Multipoint…**. Confirming may briefly move sound to the Mac speakers. Turning it off disconnects the second device and keeps its pairing.
2. Connect both devices to your earbuds and select the WF-1000XM6 as the Mac’s sound output.
3. In the menu bar panel or Audio Controls, choose a device under **Connected Devices** or click the two arrows to switch sources. The checkmark shows the playback source reported by the earbuds. Start playback on the chosen device if needed.

If Sony reports multipoint is off after it was previously enabled, **Connected Devices** and **Device Info → Devices** offer **Restore**. BudRelay also offers recovery for a first reading of Off if automatic switching is enabled. Pause playback, then click **Restore** to turn multipoint back on. The earbuds can briefly disconnect. Connect your phone in its Bluetooth settings if necessary. Turning multipoint off from BudRelay suppresses this reminder for that pair. BudRelay never turns it back on without a click.

BudRelay uses Sony multipoint. Switching leaves both Bluetooth links in place and doesn't require a Google account. The earbuds can also change sources themselves when playback starts or a call arrives. Choose **••• → Refresh Devices** if the list looks out of date. The source picker shows only active connections. Device Info also lists inactive pairings. Their names and Bluetooth addresses stay in memory while connected.

<br clear="right">

*Menu shown with sample device names and levels.*

To switch and start playback together, use **Playback Options → Switch to [device] and Play**. BudRelay verifies the switch, checks whether the destination is paused or stopped, then confirms the source again before sending Play. If the player is already playing, no extra Play command is sent. Volume controls still apply to the Mac.

## Automatic switching

To opt in, turn on **BudRelay → Settings → Switching → Switch to Mac audio automatically**. With both sources connected, BudRelay checks for a new app starting sustained audio output on the Mac. It requests fresh playback and source reports from Sony before switching. If the other device is playing or its status is unknown, BudRelay leaves it alone. Use **Use This Mac** to request an explicit handoff. Earbud calls or microphone activity on the Mac block source switching. Recording apps can also trigger this protection. BudRelay only checks activity flags. It never records audio. Choose **Switch Back** on the card to undo an automatic change. Apps that keep a silent audio stream open can be hard to detect when playback resumes.

Choose **Preferred playback device** to select **This Mac** or another paired device when both connect and are idle. Enable multipoint to load the saved devices. The preference applies once per connection, so a manual switch stays in place. **No Preference** keeps the current source. BudRelay saves a hash of the playback device identifier for each pair of earbuds.

Enable **Switch back when Mac audio stops** in the same pane or **Playback Options** to return to the previous device. Choose **Switch back after** in Switching settings for a delay of 3, 5, 10, 15, 30 or 60 seconds without eligible Mac audio. The default is five seconds. This applies only after BudRelay switched to the Mac for new playback. It checks the audio clients and both connected devices again before switching back. A call, manual source change, pause of automatic switching, changed app rules or a disconnect cancels the return. BudRelay never sends a Play command during either switch. A player that keeps its audio stream open can delay the return.

## Hold or pause switching

With this Mac active, choose **Playback Options → Stay on This Mac** for 15 minutes or an hour. BudRelay holds off on switching away. A pending switch back gets its full delay when the hold ends. Choose **End Stay on This Mac** to end it early. Switching sources, disconnecting the earbuds, pausing automatic switching or quitting BudRelay ends the hold. The earbuds can still switch on their own.

Under **Ignored Apps**, choose **Add Apps…** to exclude one or more apps. Use the minus button beside an app to remove it. Ignored apps can't trigger a switch or delay a return. BudRelay stores only their bundle identifiers locally and includes helpers whose identifiers start with the same identifier followed by a dot. Sounds played through a shared browser or a system process may be attributed to that process.

In **Playback Options**, pause automatic switching for 15 minutes or an hour. You can resume early using **Resume Automatic Switching**. The pause survives restarting BudRelay and only affects switches initiated by BudRelay. Sony can still move playback between connected devices.

## Background connections

Automatic switching, adaptive profiles and global shortcuts keep the Sony control connection open. When all three are off, BudRelay releases the connection between battery checks when the controls and finder are closed and no change is pending. Turn off **Low battery alerts**, **Notify when both earbuds reach**, **Uneven battery drain**, **Show percentage in menu bar**, **Enable battery widget**, **Save 24 hours on this Mac** and **Save 30 days of daily totals** to avoid background battery checks when the Sony controls are closed.

See [reconnect your earbuds](setup.md#reconnect-your-earbuds) if a paired device is missing.
