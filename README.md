<div align="center">

# WandDo

**Skip the touch-screen MacBook. Wave your hand — or your Apple Pencil Pro — in the air to command your Mac windows, while your iPad works as a real second display.**

*Wand + Do (sounds like "wanna do")*

[English](README.md) · [繁體中文](README.zh-TW.md)

</div>

---

![WandDo Desk Setup](docs/references/wanddo_01_desk_setup.jpg)

**Second display:** Use native Apple Sidecar from macOS Control Center for an extended iPad display; WandDo can control windows across it without WandDoPad. Alternatively, use WandDoPad for custom streaming and optional dual-camera assistance. Sidecar latency depends on the connection.

**Roadmap:** Minimal Apple Pencil Pro object and trajectory tracking independent of orientation, plus barrel haptic feedback.

## Why WandDo?

Trackpad gestures are great: drag, flick, spread your fingers, swipe between desktops. But they only work *on* the trackpad. Touch-screen Macs don't exist, and Apple's Sidecar leaves the **Apple Pencil Pro's best hardware tricks** (Squeeze haptics, Hover, and future Barrel Roll) locked away from macOS window management. Hovering 1 cm above glass isn't how a wand feels either.

**WandDo** moves the trackpad's spatial gestures into the air, using **100% public Apple APIs**:

1. **An air trackpad, no touch-screen MacBook required.** Your Mac's camera tracks your hand locally with Apple's `Vision` framework. Raise a hand and a translucent **Magic Orb** follows it. **Make a fist or pinch and hold** to grab a window, move to drag it, **open your hand** to put it down — or throw it: a quick motion as you let go snaps it to a half, maximizes, minimizes, or casts it to another screen. Use one hand or both.
2. **Apple Pencil Pro, mixed in**: Squeeze the Pencil in mid-air to grab a window with real haptic feedback, alongside the bare-hand path. Your iPad runs WandDo as a low-latency **60 fps extended Mac display** (`ScreenCaptureKit` + `VideoToolbox` H.264).
3. **Plugin gestures, built for pull requests**: every gesture is one Swift file implementing `WandGesturePlugin` in the pure-logic `WandDoCore` package, with fake-time unit tests. The built-in "Golden Four" are written exactly that way. See [CONTRIBUTING.md](CONTRIBUTING.md).
4. **Local face guard**: gestures pause when nobody is in front of the camera, when more than one person is, or when you look far away. Optionally accept only *your* face. Everything is offline; no photo is ever stored. It reduces accidental use by bystanders — it is **not** a security lock (details below).
5. **Two cameras for the blind spots**: if your Mac sits at an angle, the iPad's front camera can lend a second view. Vision estimates which screen you face. The iPad sends hand data, face count, relative face area, yaw and frame aspect ratio to the Mac. Camera images stay on the device.

![Magic Orb & Window Highlight](docs/references/wanddo_02_magic_orb.jpg)

## What You Can Do — the Golden Four
| # | Gesture | What happens |
| --- | --- | --- |
| ① Aim | Raise one hand into the upper active area (~0.04 s after the posture stabilizes) | The orb floats in, follows your palm, and softly snaps to the window under it. No special pose needed. |
| ② Grab & throw | Make a **fist or pinch and hold** → move → **open your hand** | Grab the highlighted window, drag it, drop it. Moving fast as you open: snap left/right half, maximize, minimize, or cast to the next display. A 0.15 s grace period protects against brief posture misclassification. |
| ③ Two-hand expand | Both hands **fist or pinch** (any order), pull apart / push together | Resize the window under your hands, with no prior grab. Pulled very large on release = maximize; very small = minimize. |
| ③ Two-hand spread | Both palms open, flick **outward** fast | Mission Control. Then point, make a fist/pinch to pick; a quick sideways swipe cancels. |
| ④ Palm swipe | One open palm, swipe fast **left or right** | Switch desktops — or sweep the window to the neighbouring display (setting). |
| Pencil Pro | **Squeeze** in mid-air | Grab / release with haptics; your hand then just carries the window. |

A few details that matter:

- **The grab is sticky.** Once a window is grabbed, covering your hand or leaving the camera frame for up to 1.5 seconds never drops it.
- **Native full-screen windows just work.** WandDo exits full screen first, waits for the animation, then moves the window.
- **Right hand, left hand, or both.** Handedness filtering is strict, so two hands can never fight over one orb.
- **Keyboard-proof.** A configurable ignore zone (the bottom 46% of the camera image by default) is skipped entirely — your typing hands don't count.
- **Holding a Pencil?** Switch to *Free Pointing / Pen* mode. A hand gripping a pen looks like a pinch or fist, so bare-hand grabbing is disabled there and the Pencil's Squeeze does the grabbing.
- **Face guard (local, optional strictness).** Basic protection is on by default: no face, two or more faces, or a head turned beyond ~±45° pauses gestures and tells you why. The advanced "only me" mode compares up to three enrolled angles using Vision's `VNFeaturePrintObservation`, stored **only in the macOS Keychain** (never a photo, never UserDefaults or a file), with a one-click "erase my face data" button. Honest limits: a feature print is a generic image-similarity vector, not face identification — it can't stop a photo and may accept a look-alike. Treat it as accident prevention, not security.

- **Real Extended Screen on iPad**: low-latency, hardware-encoded H.264 over your local network (`AVSampleBufferDisplayLayer` on the iPad).

- **Two Built-In Skins**: Switch live between **Arcane Dark** (cool cyan-violet glassmorphism) and **Starlight Fantasy** (warm gold-violet with subtle rotating starlight rings) — synced across Mac & iPad, with full **Reduce Motion** support.

- **Privacy-First & 100% Local**: Camera tracking and screen streaming stay on your Mac and local network. Zero cloud servers, zero analytics. Public Apple APIs only, with one optional exception: the built-in iPad virtual display (off by default) uses the private `CGVirtualDisplay` classes through the Objective-C runtime in a single file; if macOS removes them it just reports an error. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Cameras are only on when you turn them on.

![WandDo Gesture Flow](docs/references/wanddo_03_gestures.jpg)

> **Honest status:** the hand-gesture features are new in v0.3.0 and the Golden Four rework in v0.4.0 (a v1.0 release candidate). Thresholds, smoothing, and the ignore zone are sensible starting points, but every desk, light, and camera angle is different — expect to tune them in the Control Window. Bug reports with your setup are very welcome.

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

4. **Optional — add the iPad's camera**: turn on the front camera in the upper-right corner of the WandDoPad stream (off by default). Check the Mac console for incoming data.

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

- **v0.3.0** — Two-finger aiming, pinch + Pencil Squeeze hybrid locking with a 1.5 s occlusion grace, trackpad-style spatial gestures (Mission Control, Spaces, native full-screen handling), handedness filtering, two-hand resize, keyboard-area ignore zone, Mac + iPad dual-camera fusion

- **v0.4.0** *(current, v1.0-rc)* — The Golden Four (natural-raise aim, hold-to-grab & throw, two-hand expand, palm swipe) as `WandGesturePlugin`s, local face guard, two-hand tracking identity, overview pick, Safari tab actions, aim/flick accuracy fixes. See the guide for what is and isn't verified on real hardware.
- **v0.5.0** — Apple Pencil Pro Barrel Roll resize/switcher, TLS-PSK encrypted pairing, custom layouts & Homebrew Cask release

## License

MIT License — see [LICENSE](LICENSE) for details.
