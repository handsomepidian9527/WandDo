<div align="center">

# WandDo

**Skip the touch-screen MacBook. Wave your hand — or your Apple Pencil Pro — in the air to command your Mac windows, while your iPad works as a real second display.**

*Wand + Do (sounds like "wanna do")*

[English](README.md) · [繁體中文](README.zh-TW.md)

</div>

---

![WandDo Desk Setup](docs/references/wanddo_01_desk_setup.jpg)

## Why WandDo?

Trackpad gestures are great: drag, flick, spread your fingers, swipe between desktops. But they only work *on* the trackpad. Touch-screen Macs don't exist, and Apple's Sidecar leaves the **Apple Pencil Pro's best hardware tricks** (Squeeze haptics, Hover, and future Barrel Roll) locked away from macOS window management. Hovering 1 cm above glass isn't how a wand feels either.

**WandDo** moves the trackpad's spatial gestures into the air, using **100% public Apple APIs**:

1. **Tony Stark–style hand gestures**: Your Mac's camera tracks your hand locally with Apple's `Vision` framework. Point with two fingers and a translucent **Magic Orb** follows. Pinch to grab a window, move to drag it, flick to snap or cast it to another screen. Use one hand or both.

2. **Apple Pencil Pro, mixed in**: Squeeze the Pencil in mid-air to lock a window with real haptic feedback — instead of, or together with, pinching. Your iPad runs WandDo as a low-latency **60 fps extended Mac display** (`ScreenCaptureKit` + `VideoToolbox` H.264).

3. **Two cameras for the blind spots**: If your Mac sits at an angle, the iPad's front camera can lend a second view. Whichever camera sees your hand better takes over the orb. Only lightweight hand keypoints travel over the network — never video.

![Magic Orb & Window Highlight](docs/references/wanddo_02_magic_orb.jpg)

## What You Can Do

| Gesture | What happens |
| --- | --- |
| **Two fingers together** (index + middle, the rest curled) | Move the Magic Orb. Typing, resting your chin, or drinking coffee won't wake it. |
| **Pinch** (thumb + index) or **Pencil Squeeze** | Lock the window under the orb. |
| Move slowly while locked | Drag the window anywhere, including onto another display. |
| Flick left / right / up / down while locked | Snap to the left half, right half, maximize, or minimize. |
| Flick toward another display | **Cast** the window onto that screen (your iPad, or back to your Mac). |
| Open all five fingers · pinch again · squeeze again | Unlock. |
| Make a fist, then open your hand | Window overview (Mission Control). Point at a window and pinch to pick it; open your palm to cancel. |
| Drop the window, relax, then hold an open palm ~0.7 s | Summon a floating control panel. Point at an item and pinch to confirm; open your palm to close. |
| Three fingers together, swipe left or right | Switch desktops (Spaces). |
| *Two-hand mode:* grab a window, bring in the other hand, pinch with both (any order), pull apart or push together | Resize the grabbed window. Release either pinch to stop resizing and keep dragging; open the main hand to drop. While the other hand is in view, pinching again does not drop the window. |
| *Two-hand mode:* both palms open, push outward | Spread all windows. |

A few details that matter:

- **The lock is sticky.** Once a window is locked, covering your hand or leaving the camera frame for up to 1.5 seconds never cancels it.
- **Native full-screen windows just work.** WandDo exits full screen first, waits for the animation, then moves the window.
- **Right hand, left hand, or both.** Handedness filtering is strict, so two hands can never fight over one orb.
- **Keyboard-proof.** A configurable ignore zone (the bottom 25% of the camera image by default) is skipped entirely — your typing hands don't count.
- **Holding a Pencil?** Switch to *Free Pointing / Pen* mode. A hand gripping a pen looks like a pinch, so in that mode pinching is disabled and the Pencil's Squeeze does the locking.

- **Real Extended Screen on iPad**: low-latency, hardware-encoded H.264 over your local network (`AVSampleBufferDisplayLayer` on the iPad).

- **Two Built-In Skins**: Switch live between **Arcane Dark** (cool cyan-violet glassmorphism) and **Starlight Fantasy** (warm gold-violet with subtle rotating starlight rings) — synced across Mac & iPad, with full **Reduce Motion** support.

- **Privacy-First & 100% Local**: Camera tracking and screen streaming stay on your Mac and local network. Zero cloud servers, zero analytics, zero private Apple SPIs. Cameras are only on when you turn them on.

![WandDo Gesture Flow](docs/references/wanddo_03_gestures.jpg)

> **Honest status:** the hand-gesture features are new in v0.3.0. Thresholds, smoothing, and the ignore zone are sensible starting points, but every desk, light, and camera angle is different — expect to tune them in the Control Window. Bug reports with your setup are very welcome.

> Want to preview the visual themes right away? Open [`docs/references/wanddo_style_concept.html`](docs/references/wanddo_style_concept.html) in any browser.

## Requirements

- **Mac**: macOS 14.0+ (Apple Silicon recommended for hardware H.264 encoding and smooth Vision hand tracking)

- **iPad**: iPadOS 17.5+ with **Apple Pencil Pro** (for Squeeze & haptics). Hand gestures alone don't need a Pencil.

- **Xcode**: Xcode 16+ (Swift 6) & a free Apple ID for signing to your own iPad

- **Optional (Single-Screen Mac)**: [BetterDisplay](https://github.com/waydabber/BetterDisplay) to create a virtual extended screen if you don't have a physical second monitor

- WandDo connects over your local network and enables Apple's peer-to-peer networking parameters. Real-world latency over Wi-Fi, USB networking, or peer-to-peer links hasn't been measured yet.

## Quick Start

```bash
git clone https://github.com/handsomepidian9527/WandDo.git
cd WandDo
```

1. **Run `WandDoMac`**:

   - Open `Apps/WandDoMac/WandDoMac.xcodeproj` in Xcode, pick your own **Team** and unique **Bundle Identifier** under *Signing & Capabilities*, then hit **Run**.

   - In the **WandDo Control Window**, grant **Accessibility**, **Screen Recording**, and **Camera** permissions, then flip on *Camera Wand Tracking*.

2. **Run `WandDoPad`**:

   - Open `Apps/WandDoPad/WandDoPad.xcodeproj`, set your **Team** and **Bundle Identifier**, connect your iPad (with *Developer Mode* enabled), and hit **Run**.

3. **Pair & Cast**:

   - Tap your Mac in `WandDoPad` and approve it once on your Mac. You're ready to wave.

4. **Optional — add the iPad's camera**: open the iPad HUD and turn on *iPad Front Camera Assist* (off by default).

*(Tip: run `cd Packages/WandDoCore && swift test` to execute the cross-platform unit test suite.)*

More details — gestures, hand modes, permissions, the pairing & security model, a BetterDisplay walkthrough, and known limitations — are in the [detailed guide](docs/GUIDE.zh-TW.md) (Traditional Chinese).

## Architecture

```text
WandDo/
├── Packages/WandDoCore/   # Shared Swift 6 package: protocol, hand-gesture engine, camera fusion, geometry, framers & tests
├── Apps/WandDoMac/        # macOS app: Vision hand tracking, AX window engine, Magic Orb overlay, SCStream + VideoToolbox, Control Window
└── Apps/WandDoPad/        # iPadOS 17.5+ app: AVSampleBufferDisplayLayer display, Pencil Pro Squeeze/Touch engine, front-camera assist, HUD
```

## Roadmap

- **v0.1.0** — Core Mac ↔ iPad 60fps display stream, Magic Orb overlay, TOFU pairing, AX window control

- **v0.2.0** — On-device Mac camera wand tracking, mid-air Squeeze lock, free window dragging, visible Mac Control Window

- **Unreleased (next version, in development)** — Overview pick, floating palette, Safari tab actions, aim/flick accuracy fixes (straightness + rest checks, pointer dead zone, stable target, confidence gate), on-screen state chips, extended-desktop status check. See the guide for what is and isn't verified on real hardware.
- **v0.3.0** — Two-finger aiming, pinch + Pencil Squeeze hybrid locking with a 1.5 s occlusion grace, trackpad-style spatial gestures (Mission Control, Spaces, native full-screen handling), handedness filtering, two-hand resize, keyboard-area ignore zone, Mac + iPad dual-camera fusion

- **v0.4.0** — Apple Pencil Pro Barrel Roll resize/switcher, TLS-PSK encrypted pairing, custom layouts & Homebrew Cask release

## License

MIT License — see [LICENSE](LICENSE) for details.
