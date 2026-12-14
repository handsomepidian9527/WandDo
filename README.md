<div align="center">

# WandDo

**Command your Mac windows in mid-air and turn your iPad into a true extended display — no touch-screen MacBook required.**

*Wand + Do ("wanna do")*

[English](README.md) · [繁體中文](README.zh-TW.md)

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-111827?style=flat-square&logo=apple&logoColor=white)
![iPadOS 17.5+](https://img.shields.io/badge/iPadOS-17.5%2B-111827?style=flat-square&logo=ipad&logoColor=white)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white)
![License: MIT](https://img.shields.io/badge/License-MIT-2563EB?style=flat-square)

</div>

---

<!-- DEMO_MEDIA_START -->
<div align="center">

![WandDo Desk Setup](docs/references/wanddo_01_desk_setup.jpg)

*Placeholder — live cross-display air-drag demo video / GIF coming next.*

</div>
<!-- DEMO_MEDIA_END -->

## Highlights

- **Air Drag Across Real Extended Displays** — Raise a hand to summon the **Magic Orb**, make a fist or pinch to grab a window, and pull it straight across the Mac ↔ iPad boundary onto an independent extended desktop.
- **Built-In Virtual Display (Optional)** — Flip one switch in the Mac Control Window to spawn a dedicated `1194×834@2x` (`60 Hz`) extended screen for `WandDoPad` over local `ScreenCaptureKit` + H.264 — no third-party virtual monitor required (still works with BetterDisplay or Sidecar).
- **Dual-Camera Weighted Handoff & Anti-False-Trigger** — Combines Mac + iPad front cameras using primary-hand centrality and orb screen locality (recommended setup: place Mac & iPad **side-by-side in parallel**), guarded by a `46%` keyboard ignore zone and eye-rub / face-overlap filtering.
- **Local-First & Plugin-Ready** — All `Vision` tracking and LAN streaming run strictly on-device with zero cloud servers. Every gesture is an isolated `WandGesturePlugin` in `WandDoCore` (`372` unit tests).

## Gestures

| Gesture | Action | What happens |
| --- | --- | --- |
| **① Aim** | Raise one hand into the upper active zone (`~0.04 s`) | The Magic Orb appears, follows your palm, and softly highlights the window underneath. |
| **② Grab & Drag** | **Fist or pinch & hold** → move → **open hand** | Grabs and drags the window across displays (`1.5 s` occlusion grace). Cross-display drops skip flick/edge-snap so windows stay put; same-screen flicks snap half-screen, maximize, minimize, or cast. |
| **③ Two-Hand Resize** | Both hands **fist or pinch**, pull apart / push together | Resizes the window in place without grabbing first (large = maximize, small = minimize). |
| **③ Two-Hand Spread** | Both palms open, flick **outward** fast | Opens Mission Control; point and fist/pinch to pick, or swipe sideways to cancel. |
| **Apple Pencil Pro** | **Squeeze** in mid-air | Grabs / releases with haptic feedback while your hand carries the window. *(Pen mode disables bare-hand grabs so holding the Pencil doesn't conflict.)* |
| **④ Palm Swipe** | `⏸️ Paused (Known Issue)` | Code & unit tests are preserved in `WandDoCore`, disabled by default to avoid conflicting with normal aiming and cross-display handoff. PRs welcome. |

<div align="center">

![Magic Orb & Window Highlight](docs/references/wanddo_02_magic_orb.jpg)

</div>

<details>
<summary><strong>Privacy, Face Guard, Visual Skins & Private API Note</strong></summary>

- **Zero Cloud, Local Face Guard**: No photos or camera streams ever leave your local devices. Basic Face Guard pauses gestures when no face, multiple faces, or a head turned beyond `~±45°` is detected. Optional "Only Me" mode stores `VNFeaturePrintObservation` vectors in **macOS Keychain** only (never files or `UserDefaults`) with one-click deletion — treat it as accident prevention, not a security lock.
- **Public Apple APIs + 1 Optional Exception**: `WandDoPad` and all Mac hand-tracking, streaming (`SCStream` / `VideoToolbox`), and `AXUIElement` paths use **100% public Apple APIs**. The single optional exception is the Mac-only built-in virtual display toggle (off by default), which accesses `CGVirtualDisplay` via Objective-C runtime in [`VirtualDisplayService.swift`](Apps/WandDoMac/Sources/Display/VirtualDisplayService.swift) and degrades gracefully with an error message if unavailable.
- **Two Live Skins**: Switch between **Arcane Dark** and **Starlight Fantasy** across Mac & iPad with full **Reduce Motion** support. Preview them in [`docs/references/wanddo_style_concept.html`](docs/references/wanddo_style_concept.html).
- **Network Latency Note**: Local peer-to-peer parameters are enabled (`TCP_NODELAY`); formal Wi-Fi vs. USB latency benchmarks haven't been measured yet.

</details>

## Quick Start

**Requirements:** macOS `14.0+` (Apple Silicon recommended), iPadOS `17.5+` (Apple Pencil Pro optional for Squeeze), Xcode `16+` (`Swift 6`) & a free Apple ID for iPad signing.

```bash
git clone https://github.com/handsomepidian9527/WandDo.git
cd WandDo
```

1. **Launch `WandDoMac`**: Open `Apps/WandDoMac/WandDoMac.xcodeproj`, set your Team & Bundle ID, and **Run**. Grant **Accessibility**, **Screen Recording**, and **Camera** permissions, turn on *Camera Wand Tracking*, and optionally flip on **Built-in iPad Extended Virtual Display**.
2. **Launch `WandDoPad`**: Open `Apps/WandDoPad/WandDoPad.xcodeproj`, set your Team & Bundle ID, run on your iPad, tap your Mac to pair, place Mac & iPad **side-by-side in parallel**, and toggle the top-right front camera if using dual-camera handoff.
3. **Run Core Tests**: `cd Packages/WandDoCore && swift test` (`372` tests across `57` suites).

For detailed gesture tuning, permissions, BetterDisplay setup, and known limits, see [docs/GUIDE.zh-TW.md](docs/GUIDE.zh-TW.md) and [CONTRIBUTING.md](CONTRIBUTING.md).

## Architecture

```text
WandDo/
├── Packages/WandDoCore/   # Pure Swift 6 logic: protocol, Golden Four plugins, dual-camera fusion, geometry & 372 tests
├── Apps/WandDoMac/        # macOS app: Vision tracking, AX window engine, Magic Orb overlay, SCStream + VirtualDisplay
└── Apps/WandDoPad/        # iPadOS 17.5+ app: AVSampleBufferDisplayLayer display, Pencil Pro engine, front-camera assist
```

## Roadmap

- **v0.1.0 – v0.4.0** — `60 fps` Mac ↔ iPad streaming, Magic Orb skins, TOFU pairing, AX window control, Golden Four `WandGesturePlugin` architecture, local Face Guard, Safari tab actions.
- **v0.5.x *(current)*** — Built-in `CGVirtualDisplay` extended screen toggle, dual-camera weighted handoff (`orbSource` + hand centrality), eye-rub & `46%` desk ignore guard, cross-display drop anti-bounce, edge snap preview & Sidecar compatibility; Palm Swipe paused pending UX rework.
- **Next** — Re-integrating **Apple Pencil Pro** (orientation-independent tracking, Barrel Roll, haptics), Palm Swipe UX redesign, TLS-PSK encrypted pairing, and Homebrew Cask release.

## Known Issues

- **Palm Swipe (④)**: Paused by default to avoid conflicting with normal aiming and cross-display handoff.
- **Permission re-prompt on restart**: Restarting (or rebuilding) the Mac app may require re-granting macOS permissions.
- **iPad Air camera instability in strong ambient light**: Under bright lighting, the iPad Air front camera can struggle to capture hands reliably, causing missed detections when idle/still/open or extra false detections.
- **Tracking stalls when another person faces the iPad**: When someone nearby faces the iPad camera, hand tracking can stall and stop detecting the user's hand.
- **Two-Hand Resize instability**: Two-hand window zooming/resizing can behave inconsistently in real-world use.

## Acknowledgements

- Virtual display runtime interface references [KhaosT/CGVirtualDisplay](https://github.com/KhaosT/CGVirtualDisplay) (`Apache-2.0`) and [Stengo/DeskPad](https://github.com/Stengo/DeskPad) (`MIT`). No GPL code is included. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## License

MIT License — see [LICENSE](LICENSE).
