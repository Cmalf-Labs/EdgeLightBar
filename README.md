# <img width="64" height="64" alt="EdgeLightBar icon" src="https://github.com/user-attachments/assets/83bbf5fb-052c-4171-b3e3-a0b32495d00d" /> EdgeLightBar

**A ring light that lives on the edges of your screen.**

EdgeLightBar is a lightweight macOS menu bar utility that turns your display border into a soft fill light for video calls — brightness, color temperature, and display targeting, one click away. It brings the Edge Light experience to Intel Macs and older macOS versions that don't get Apple's version in macOS Tahoe 26.2.

<div align="center">

![EdgeLightBar preview](https://github.com/user-attachments/assets/0ecaa570-8295-4035-b8a2-c5ef180a684c)

</div>

## Features

- **Instant toggle** — from the menu bar, or anywhere with the global shortcut **⌃⌥⌘L** (no permission required)
- **Brightness that behaves like the real thing** — the slider widens and narrows the light band, just like Apple's Edge Light
- **Color temperature** — from warm candlelight to cool daylight, matched to your room
- **Pointer-aware** — the light recedes around your mouse pointer near the screen edges, so content underneath stays readable
- **Any display** — target a single monitor or light up all of them; the ring scales proportionally from a 13″ laptop to an ultrawide
- **Exclude from Capture** — keep the glow out of screenshots and recordings (where supported)
- **NeonLight Fun** — Blue, Purple, and Gold presets with Static, Blink, and Move effects
- **Launch at Login** and **automatic update checks** built in
- **Private by design** — no telemetry, no tracking, no accounts

<details>
<summary>See the menu</summary>
<img src="https://github.com/user-attachments/assets/2b95c3a4-a1d3-4857-9d25-0c0838dd7a1b" alt="EdgeLightBar menu">
</details>

## Requirements

- macOS Ventura 13.5 or later
- Intel or Apple silicon

## Install

### Prebuilt (recommended)

1. Download the latest `.dmg` from [GitHub Releases](https://github.com/Cmalf-Labs/EdgeLightBar/releases).
2. Drag **EdgeLightBar** into `/Applications` and launch it.
3. First launch only: right-click the app and choose **Open** (the app is not notarized).

### Build it yourself

```bash
git clone https://github.com/Cmalf-Labs/EdgeLightBar.git
cd EdgeLightBar
open EdgeLightBar.xcodeproj
```

Then build and run in Xcode.

## Usage

Click the EdgeLightBar icon in the menu bar to toggle the light and adjust brightness and color temperature. With multiple monitors, use **Switch Monitor** to cycle the target display or enable **All Monitors** to show the overlay on every screen. For screen recording, try **Exclude from Capture** — behavior can vary by capture method and app.

Tip: Edge Light works best in dim rooms. Raise your display brightness for a stronger fill, and match the color temperature to your room lighting.

## FAQ

| Question | Answer |
| :--- | :--- |
| **How is this different from Apple's Edge Light?** | Apple's version requires Apple silicon and macOS Tahoe 26.2+, and only appears during video calls. EdgeLightBar works on Intel Macs and macOS 13.5+, and is available any time from the menu bar. |
| **Is there a keyboard shortcut?** | Yes — **⌃⌥⌘L** toggles the light from any app. |
| **Does it update itself?** | It checks GitHub Releases automatically (can be turned off in the menu) and offers the new version when one is available. |
| **Is there any telemetry?** | No. EdgeLightBar never tracks your activity or sends data to third parties. The only network request is the optional update check. |

## Contributing

Contributions, bug reports, and feature suggestions are welcome.

- Fork the repo and open a pull request.
- Or [open an issue](https://github.com/Cmalf-Labs/EdgeLightBar/issues) to suggest an enhancement or report a bug.
- All levels of contributors are encouraged to participate.

## Support

If EdgeLightBar brightens your calls, consider supporting its development. Donation QR codes are also available in the app under **Donate**.

- Binance Pay ID: `96771283`
- Bybit Pay ID: `117943952`
- Solana (SOL): `CMALF2xvsZPE6ygTnQgj25pCjdDryewYJWXpRw4fqfM3`
- EVM (ETH/BSC/etc): `0xbeD69b650fDdB6FBB528B0fF7a15C24DcAd87FC4`

## Acknowledgments

EdgeLightBar is developed and maintained by [Cmalf-Labs](https://github.com/Cmalf-Labs), and made with ❤️ for the Mac and Hackintosh community.

## License

EdgeLightBar is free software released under the **GNU General Public License v3.0 or later**. You can redistribute it and/or modify it under the terms of this license. See the [LICENSE](LICENSE) file for details.
