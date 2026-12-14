# D100 Bar

D100 Bar is a macOS menu bar app for controlling a Van Rysel D100 trainer over Bluetooth FTMS. It runs on Apple silicon with macOS 13 or later.

## Download

Download [D100 Bar 1.2.0 for Apple silicon](https://github.com/martina3visiol/van-rysel-d100-bar/releases/download/v1.2.0/D100Bar-1.2.0-macOS-arm64.dmg), open the disk image, and drag **D100 Bar** into **Applications**. Launch the app and click the trainer icon in the menu bar.

The disk image contains an ad hoc-signed build. This release has no Developer ID signature or Apple notarization, so Gatekeeper can block it on first launch. See [Apple's guidance for opening downloaded apps](https://support.apple.com/en-us/102445), or build the app locally from source.

## App previews

| ERG target | Slope simulation |
| :---: | :---: |
| <img src="docs/screenshots/erg.png" alt="ERG panel showing an adjustable 150 watt target" width="325"> | <img src="docs/screenshots/slope.png" alt="Slope panel showing a 3 percent gradient" width="325"> |

Both panels show example readings.

## Ride in Zwift while D100 Bar controls the trainer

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

These screenshots were cropped and redacted to remove personal details.

## Controls

- **ERG** applies each valid target as soon as you change a digit. Each **−** or **+** changes only its own digit. Double-click at the edge to wrap from 0 to 9 or from 9 to 0. The tested D100 reports a target range of **50–600 W**. If an intermediate edit falls outside the range, keep changing digits until the value is valid.
- **⌥Z** lowers the target by 10 W and **⌥X** raises it by 10 W. The first step is immediate. Hold either shortcut for **1 second** to repeat every **0.5 seconds**. The on-screen toast shows the requested target and when the trainer confirms it. Use **Power shortcuts** in the panel to turn the shortcuts off.
- **Resistance** lets you select a fixed level. **Slope** lets you select a simulated gradient. Press **Set resistance** or **Set slope** to apply the selected value.
- **Stop** ends the active trainer command while keeping the connection and live readings available. Use **Disconnect** to release the D100 so Zwift or another app can take control.

## Connection tips

The D100 has one Bluetooth connection available for these apps. If D100 Bar cannot find the trainer, verify that it is powered on and that Zwift, Zwift Companion, or OneLap Fit has released it. When switching back to direct control by Zwift, disconnect in D100 Bar first, then pair the D100 as **Resistance** in Zwift.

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
