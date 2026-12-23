# D100 Bar

D100 Bar is a macOS menu bar app for controlling a Van Rysel D100 trainer over Bluetooth FTMS. It supports Apple silicon and Intel Macs running macOS 13 or later.

## Download

Download [D100 Bar 1.2.5 for macOS](https://github.com/martina3visiol/van-rysel-d100-bar/releases/download/v1.2.5/D100Bar-1.2.5-macOS-universal.dmg), open the disk image, and drag **D100 Bar** into **Applications**. Launch the app and click the trainer icon in the menu bar.

The disk image contains an ad hoc-signed build. This release has no Developer ID signature or Apple notarization, so Gatekeeper can block it on first launch. See [Apple's guidance for opening downloaded apps](https://support.apple.com/en-us/102445), or build the app locally from source.

## App previews

| ERG target | Slope simulation |
| :---: | :---: |
| <img src="docs/screenshots/erg.png" alt="ERG panel showing an adjustable 150 watt target" width="325"> | <img src="docs/screenshots/slope.png" alt="Slope panel showing a 3 percent gradient" width="325"> |

Both panels show example readings. The ERG screenshots show the earlier layout. In version 1.2.5, **+** sits above each digit and **−** below it.

## Ride in Zwift while D100 Bar controls the trainer

### Share the D100 connection on the same Mac

**One trainer, one Mac, no separate power meter.** Zwift reads the D100's power for your avatar and activity recording. D100 Bar uses the same Bluetooth link to set the ERG target from the menu bar or keyboard, while your ride continues in Zwift. With **Resistance** left empty in Zwift, route gradients and workout steps leave the trainer load under D100 Bar's control.

1. Start Zwift and D100 Bar on the same Mac. In Zwift, open **Paired Devices** and pair the D100 directly over the Mac's Bluetooth under **Power Source**. Zwift Companion can still be used during the ride. Leave Companion's Bluetooth bridging off for the D100.
2. Check **Resistance** in Zwift. If pairing the D100 filled that slot automatically, unpair it from **Resistance** and verify that the D100 remains selected under **Power Source**.
3. Keep Zwift open and click **Connect** in D100 Bar. Look for **Ready · Shared Bluetooth**. If macOS prompts for Bluetooth access, grant it before retrying.
4. Start an easy free ride and check that Zwift shows power as you pedal. Change the ERG target in D100 Bar with the digits or **⌥Z / ⌥X**. The toast should show **Confirmed by trainer** while Zwift continues to show measured watts.
5. To give Zwift control of the trainer again, use **Disconnect** in D100 Bar and pair the D100 under **Resistance** in Zwift.

If you see **Shared Bluetooth · Read only**, close Zwift so it frees the link. Click **Disconnect**, then **Connect** in D100 Bar and wait for **Ready**. This direct connection reads your unit's control limits and saves them on your Mac. Disconnect D100 Bar, then repeat the Zwift steps above. D100 Bar reuses those limits on the shared link because querying them can disconnect both apps. If you update the trainer firmware, repeat the direct connection to refresh the limits.

D100 Bar includes verified limits for D100 Zwift Edition model 355194 with firmware 0.108. Each installation discovers its own trainer and keeps learned limits in local macOS preferences.

### Use a separate power meter

Use a separate power meter, such as power pedals or a crank-based meter. Zwift uses that meter to move your avatar, and D100 Bar uses the D100's Bluetooth connection to set the trainer load.

1. In Zwift, open **Paired Devices** using the connection icon on the home screen. Wake up your power meter by turning the pedals and select it under **Power Source**.
2. Leave **Resistance** empty and remove any remaining D100 pairing, including **Cadence** if it was selected. You can pair your power meter or a separate sensor for cadence. If Zwift keeps reconnecting to the D100, temporarily turn off **Enable Background Pairing** under **Pairing Options**.
3. Click the trainer icon in the Mac menu bar, then **Connect** in D100 Bar. Allow Bluetooth access when macOS asks. Start the ride in Zwift and adjust the target in D100 Bar.

During the ride, Zwift shows power from your meter and D100 Bar shows power reported by the trainer. The readings can differ. The ERG target stays under your control in D100 Bar, so route gradients and workout steps in Zwift do not change the trainer load.

[Zwift pairing guide](https://support.zwift.com/en_us/connecting-your-devices-for-cycling-HJIFDrw5S) · [Pairing a power meter](https://zwift.helpjuice.com/gearing-up-for-your-first-ride/connecting-a-power-meter)

### Screenshots from Zwift

| D100 Bar ERG panel | ERG confirmation overlay |
| :---: | :---: |
| <img src="docs/screenshots/zwift-erg-panel.png" alt="D100 Bar setting an ERG target of 140 W over Zwift" width="460"> | <img src="docs/screenshots/zwift-erg-toast.png" alt="D100 Bar overlay confirming a 130 W target over Zwift" width="460"> |

These screenshots were cropped and redacted to remove personal details. The panel capture shows the updated trainer glyph.

## Reply timeouts

After 3 seconds without a matching FTMS reply, D100 Bar warns you and discards queued changes. It waits 3 more seconds for the outstanding reply. If it still has no confirmation, it attempts one reconnect to the same trainer. The previous load may still be active. Select a new target or press **Stop**. D100 Bar never replays the old target on reconnect. A timeout during Stop or Disconnect ends the session with a warning and no automatic reconnect.

To inspect command bytes, Bluetooth write acknowledgements, FTMS replies and elapsed milliseconds on this Mac, run `/usr/bin/log show --last 2h --style compact --predicate 'subsystem == "it.traininglife.D100Bar" AND category == "FTMS"'`. The local system log includes target values in the command bytes.

## Controls

- **ERG** updates the display immediately and sends the last valid target after 400 ms without another edit. An invalid edit cancels the pending change. Each **−** or **+** changes only its own digit. Double-click at the edge to wrap from 0 to 9 or from 9 to 0. The tested D100 reports a target range of **50–600 W**. If an intermediate edit falls outside the range, keep changing digits until the value is valid.
- **⌥Z** lowers the target by 10 W and **⌥X** raises it by 10 W. The display changes immediately. Shortcut edits use the same 400 ms delay. Hold either shortcut for **1 second** to repeat every **0.5 seconds**. The on-screen toast shows the requested target and when the trainer confirms it. Use **Power shortcuts** in the panel to turn the shortcuts off.
- **Resistance** lets you select a fixed level. **Slope** lets you select a simulated gradient. Press **Set resistance** or **Set slope** to apply the selected value.
- **Stop** ends the active trainer command while keeping the connection and live readings available. **Disconnect** ends D100 Bar's connection. Another app on the Mac can keep using the shared Bluetooth link.

## Connection tips

The D100 has one physical Bluetooth connection. Apps on the same Mac can share it through CoreBluetooth. If D100 Bar cannot find the trainer, verify that it is powered on and release any connection held by another device, such as a phone running Zwift Companion or OneLap Fit. When switching back to direct control by Zwift, disconnect in D100 Bar first, then pair the D100 as **Resistance** in Zwift.

The Zwift Edition was tested with firmware 0.108. Other D100 revisions can report a different model identifier or different control ranges. D100 Bar checks the advertised name and Bluetooth model before enabling trainer control.

## Build on the Mac

From this directory, with Apple's Command Line Tools installed:

```sh
bash test.sh
bash build.sh
open "build/D100 Bar.app"
```

Run `bash package-dmg.sh` to create a disk image with an Applications shortcut and print its SHA-256 checksum.

D100 Bar is an independent project. Van Rysel and Zwift are product names used to describe compatibility.

## License

The D100 Bar source code is available under the [MIT License](LICENSE). Third-party imagery in the Zwift screenshots remains the property of its respective rights holders.
