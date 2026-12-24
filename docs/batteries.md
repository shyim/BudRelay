[BudRelay](../README.md)

# Batteries and device information

Check one headset battery or the left earbud, right earbud and case separately. A bolt means the device reported charging. A dash means the latest reading has no percentage. A reading with a time is the last known value.

## Bluetooth headphones

Select the paired headphones in **System Settings → Sound → Output**. If the device offers standard Bluetooth audio (A2DP) without a Sony control service or Fast Pair Message Stream, BudRelay asks macOS for its battery percentage. **Device Info → Overview** also shows the Bluetooth signal in dBm when available. A value closer to zero means a stronger signal.

On the MINISO-MS216, macOS reported one percentage. BudRelay uses that value in the menu, connection card, widget, low battery alerts and **Device Info → Battery** chart. The headset reading gives no information about individual earbuds, the charging case or charging status. Charge targets, uneven drain and remaining listening time require separate earbud readings.

The macOS battery properties are undocumented and can be absent or stale. A refresh reads the latest value cached by macOS. Zero can also mean that a device has no reading, so BudRelay treats it as unavailable on this connection. Reconnect and Mac audio controls work independently of battery reporting.

## Battery cards

BudRelay can read three-part battery updates from the paired [Fast Pair Message Stream](https://developers.google.com/nearby/fast-pair/specifications/extensions/deviceinformation#battery_updated) without a Sony control connection. Supported Sony over-ear models also use the single battery layout.

When the WF-1000XM6 becomes the active output, a small card shows the three battery levels. While the earbuds remain selected, a matching [Fast Pair battery advertisement](https://developers.google.com/nearby/fast-pair/specifications/extensions/batterynotification) can also trigger a refresh when you open the case. This depends on the earbuds broadcasting a name and a display request. The card reads values from your paired earbuds.

BudRelay also listens for [Fast Pair battery updates](https://developers.google.com/nearby/fast-pair/specifications/extensions/deviceinformation) over the selected, paired device’s Message Stream. Find My Earbuds shares that channel. A [charging flag](https://developers.google.com/nearby/fast-pair/specifications/extensions/batterynotification) can arrive with an unknown percentage. In that case the app shows the bolt and a dash. Other nearby advertisements never supply live battery levels.

When a bud goes into the case, the tested WF-1000XM6 sent a placeholder zero over Sony and an unknown level with the charging flag clear over Fast Pair. BudRelay ignores that zero and checks the remaining bud for an explicit charging report. Removing a bud or closing the case alone can't confirm charging. If updates stop, the last valid reading for each part appears with its own time for up to 24 hours. **Was charging** describes the last reading. It doesn't confirm charging is still in progress. Live readings expire on disconnection or after five minutes without an update.

The app checks for low batteries every two minutes and when readings change. Each component warns once at or below its threshold unless the device reports charging. It can warn again after rising more than five percentage points above that threshold. Both types of card are silent, work with the main window closed, and have independent switches in **BudRelay → Settings**.

## Charging history

<img src="images/charging-history.png" width="412" alt="Left earbud charging with an estimate to 80 percent and right earbud with a change between readings">

*Sample data showing a confirmed session and a gap between readings.*

In **Device Info → Battery**, choose Left, Right or Case to see **Charging History**. Each observed session shows its time span and change in percentage points when levels are available. The chart uses larger points for confirmed charging. **Between readings** marks a higher level reported after at least 30 seconds away. The times bound the gap and can't tell you when charging began or ended.

During confirmed charging, the estimate uses at least five minutes of readings, two increases and three percentage points of gain. A missing level interrupts the estimate. A decline or gap over five minutes starts a new session. Estimates disappear after five minutes without an increase. The target is 100% or the enabled Battery Care limit reported by the earbuds. The case uses 100%. Charging can slow near the target.

By default history stays in memory. **Save 24 hours on this Mac** also keeps recent samples, charging sessions and last reports between launches and enables battery checks every two minutes. Turning saving off removes stored readings across all pairs. **Clear History…** clears these records for the current pair. Device Info can show the most recent profile when the earbuds are offline. Live readings require normal Bluetooth audio.

## Menu bar and battery alerts

Turn on **Settings → Battery → Show percentage in menu bar** to show the headset level or the lower of two known earbud levels next to the icon. With one bud connected, BudRelay uses that bud. A bolt means either earbud or the case is charging. Open the menu for all available readings. The percentage clears after five minutes without an earbud reading, on output changes and during LDAC.

**Low battery alerts** has separate thresholds for headphones and the case. Both default to 20%. Choose **Off** for the case to keep only earbud warnings.

**Notify when both earbuds reach** is off by default. Choose **80%** or **100%** for a silent BudRelay card. After BudRelay observes a level below the target, it waits for fresh percentages from both buds at or above the target. Leave the app running. The alert can arrive on reconnection within 24 hours, including when charging finished inside the case. It rearms after a drop of at least three points. If Battery Care limits charging to 80%, choose 80%. The alert setting doesn't change the earbuds' charging limit.

**Uneven battery drain** is off by default. Choose how many more percentage points one side must use to trigger a silent alert. BudRelay compares the change on both sides over the same listening interval. It requires at least ten minutes of playback together and confirmation at least a minute later. Different starting charge levels alone never trigger it. Pauses, missing levels, a recharge, a new connection or gaps over five minutes break the measurement. You can use this without saving battery history to disk.

## Battery widget

Enable **Settings → Battery → Enable battery widget**, then choose **BudRelay → Earbud Batteries** in the macOS widget gallery. Small and medium sizes show one headset level or the left, right and case levels, with a timestamp. Leave BudRelay running on normal Bluetooth audio. The app requests battery readings every two minutes when enabled. macOS schedules widget updates.

This locally signed build uses an opt-in, read-only exchange through the Mac’s distributed notification center. Other local apps can observe or imitate the shared charge levels, charging flags and sample time. It carries no names, Bluetooth addresses, track data or device commands. Disabling the switch stops sharing and requests a widget refresh.

## Device Info

Open **Device → Device Info** (⌘5), click the info button in Audio Controls or choose **More → Device Info…** in the menu bar.

- **Overview** reports Mac audio and its codec, Sony controls, each earbud and the firmware version. A bud shows **Disconnected** only when Sony reports it. **Unknown** means there is no current reading. If a bud is missing, BudRelay checks again every ten seconds while Overview is active. Select **Refresh** to check immediately. Last connected is the time BudRelay observed the pair become the Mac’s selected output, including when BudRelay starts with it already selected. A nickname applies in BudRelay only. To restore the original name, clear the field and save.
- **Battery** shows one headset chart or separate charts for the two earbuds and the case. The estimate projects the recent discharge of each bud and uses the shorter time. It requires at least ten minutes of observed playback and a drop of at least two percentage points on both sides. Charging, pauses, reconnects, rising levels and gaps over five minutes interrupt the estimate. Changes in sound settings or volume can change the actual runtime.
- **Usage** shows observed listening sessions, playback time, time using both buds and the discharge rate for each side. The shared playback row compares the percentage points lost by each earbud over exactly the same intervals. Each hourly rate needs ten minutes of playback and two percentage points of discharge. Charging, missing readings, gaps over five minutes and reconnects interrupt measurement. These estimates use the same 24-hour history as the battery chart. They exclude LDAC and periods when BudRelay has no readings. This pair provides no maximum capacity or battery health percentage.
- **Devices** lists the pairings stored on your earbuds and the active playback source. Select **Disconnect…** on the other device to free a connection, then **Connect…** on a saved device. Confirm each action in the dialog. This keeps the pairing intact. BudRelay checks the updated list before confirming success and protects the current Mac from disconnection.
- **Save 30 days of daily totals** under **Usage** is optional for each pair. Compare hourly drain over the last 7 calendar days with the previous 23 days. Each period needs at least 30 minutes with both buds playing and a drop of at least 3 percentage points per side. Rates use total drop divided by total time. Volume and listening modes affect these figures. They cannot establish battery capacity or degradation. Turn off the option to delete that pair’s daily totals. **Clear History** under **Battery** also clears them.
- **History** shows recent wake, case, Bluetooth, output and control events, newest first. Use **Copy Log** to copy timestamps and events or **Clear History…** to remove them. This log is separate from battery history.

## Connection diagnostics

Mac audio and Sony controls use separate connections. If the control link drops while BudRelay is reading settings, it retries up to twice while the same earbuds are selected. If the interruption happened during a change, use **Retry** to read the resulting state before making another change. BudRelay never repeats the change on a new connection.

Sony controls and Fast Pair each send Bluetooth data on a separate worker. A write that stalls for 800 ms times out while the interface stays available. If a playback switch check gets no reply, BudRelay checks the control connection before making any further changes.

**History** distinguishes a Bluetooth write timeout from an unresponsive interface. A background check records a local timestamp if the main queue fails to answer for at least four seconds while the monitor is running. If the interface recovers, the entry includes the observed delay. If the app quits during the delay, the next launch reports the interruption. Sleep resets the check. These events indicate symptoms and don’t identify the cause by themselves.

See [privacy and local storage](privacy.md) for retention and sharing details.
