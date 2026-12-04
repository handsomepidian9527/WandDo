<div align="center">

# WandDo

**Wave your Apple Pencil Pro like a magic wand to command your Mac windows — while your iPad works as a real second display.**

*Wand + Do (sounds like "wanna do")*

[English](README.md) · [繁體中文](README.zh-TW.md)

</div>

---

![WandDo Desk Setup](docs/references/wanddo_01_desk_setup.jpg)

## Why WandDo?

Apple's Sidecar turns your iPad into a great second monitor — but it leaves the **Apple Pencil Pro's best hardware tricks** (Squeeze haptics, Hover, and future Barrel Roll) locked away from macOS window management. And hovering 1 cm above glass isn't how a real wand feels.

**WandDo** brings two ideas together using **100% public Apple APIs**:

1. **Spatial Wand Aiming (On-Device Camera Vision)**: Point and move in mid-air in front of your Mac. Your Mac's camera tracks your hand/wand locally using Apple's `Vision` framework and floats a translucent **Magic Orb** across your desktop — inspired by Apple's Eye Tracking pointer.

2. **Tactile Mid-Air Squeeze + Real Extended Display**: Your iPad runs WandDo as a low-latency **60 fps extended Mac display** (`ScreenCaptureKit` + `VideoToolbox` H.264), while forwarding Apple Pencil Pro's **mid-air Bluetooth Squeeze** with real haptic feedback.

Point with the orb. Squeeze to lock onto a window. Move smoothly to reposition it, or flick to snap and cast it straight across screens.

![Magic Orb & Window Highlight](docs/references/wanddo_02_magic_orb.jpg)

## What You Can Do

- **Mid-Air Spatial Aiming**: On-device `AVFoundation` + `Vision` tracking drives a smooth, eye-tracking-style Magic Orb — no need to stay trapped 1 cm above the iPad glass.

- **Squeeze to Lock (with Haptics)**: Give your Apple Pencil Pro a quick squeeze in mid-air to lock onto the highlighted window with crisp barrel haptic feedback.

- **Drag, Snap, or Cast Across Displays**:

  - Move gently while locked → freely reposition the window.

  - Quick flick Left / Right / Up / Down → snap Left Half, Right Half, Maximize, or Minimize.

  - Flick toward an adjacent monitor → **cast** the window straight onto your iPad second display (or back to your Mac).

- **Real Extended Screen on iPad**: Low-latency hardware-encoded H.264 stream (`AVSampleBufferDisplayLayer`) over USB-C, LAN, or peer-to-peer Wi-Fi (AWDL).

- **Two Built-In Skins**: Switch live between **Arcane Dark** (cool cyan-violet glassmorphism) and **Starlight Fantasy** (warm gold-violet with subtle rotating starlight rings) — synced across Mac & iPad, with full macOS **Reduce Motion** support.

- **Privacy-First & 100% Local**: Camera tracking and screen streaming stay strictly on your Mac and local network. Zero cloud servers, zero analytics, zero private Apple SPIs.

![WandDo Gesture Flow](docs/references/wanddo_03_gestures.jpg)

> Want to preview the visual themes right away? Open [`docs/references/wanddo_style_concept.html`](docs/references/wanddo_style_concept.html) in any browser.

## Requirements

- **Mac**: macOS 14.0+ (Apple Silicon recommended for hardware H.264 encoding and Neural Engine Vision tracking)

- **iPad**: iPadOS 17.5+ with **Apple Pencil Pro** (for Squeeze & haptics)

- **Xcode**: Xcode 16+ (Swift 6) & a free Apple ID for signing to your own iPad

- **Optional (Single-Screen Mac)**: [BetterDisplay](https://github.com/waydabber/BetterDisplay) to create a virtual extended screen if you don't have a physical second monitor

## Quick Start

```bash
git clone https://github.com/handsomepidian9527/WandDo.git
cd WandDo
```

1. **Run `WandDoMac`**:

   - Open `Apps/WandDoMac/WandDoMac.xcodeproj` in Xcode, pick your own **Team** and unique **Bundle Identifier** under *Signing & Capabilities*, then hit **Run**.

   - Grant **Accessibility**, **Screen Recording**, and **Camera** permissions from the WandDo Control Window.

2. **Run `WandDoPad`**:

   - Open `Apps/WandDoPad/WandDoPad.xcodeproj`, set your **Team** and **Bundle Identifier**, connect your iPad (with *Developer Mode* enabled), and hit **Run**.

3. **Pair & Cast**:

   - Tap your Mac in `WandDoPad` and approve it once on your Mac. You're ready to wave.

*(Tip: run `cd Packages/WandDoCore && swift test` to execute the cross-platform unit test suite.)*

More details — permissions, the pairing & security model, a BetterDisplay walkthrough, and known limitations — are in the [detailed guide](docs/GUIDE.zh-TW.md) (Traditional Chinese).

## Architecture

```text
WandDo/
├── Packages/WandDoCore/   # Shared Swift 6 package: protocol, Quartz geometry, flick classifier, framers & tests
├── Apps/WandDoMac/        # macOS app: Vision camera wand tracker, AX window engine, Magic Orb overlay, SCStream + VideoToolbox
└── Apps/WandDoPad/        # iPadOS 17.5+ app: AVSampleBufferDisplayLayer display, Pencil Pro Squeeze/Touch engine, HUD
```

## Roadmap

- **v0.1.0** — Core Mac ↔ iPad 60fps display stream, Magic Orb overlay, TOFU pairing, AX window control

- **v0.2.0** *(current)* — On-device Mac camera spatial wand tracking, mid-air Squeeze toggle lock, free window dragging, visible Mac control window

- **v0.3.0** — Apple Pencil Pro Barrel Roll resize/switcher, TLS-PSK encrypted pairing, custom layouts & Homebrew Cask release

## License

MIT License — see [LICENSE](LICENSE) for details.
