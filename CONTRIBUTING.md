# Contributing a gesture to WandDo

WandDo's gestures are plugins. Each one is **one Swift file** in
`Packages/WandDoCore/Sources/WandDoCore/Gestures/` that implements `WandGesturePlugin`.
The built-in "Golden Four" (`AimGesture`, `GrabThrowGesture`, `TwoHandExpandGesture`, `PalmSwipeGesture`) are written exactly this way, so read one of them first (`PalmSwipeGesture.swift` is the shortest).

Everything here is pure logic: no UI, no AX, no camera, no clock. That is what makes a gesture testable with fake time.

## Rules

- 100% public Apple APIs. No private SPI.
- Swift 6 strict concurrency, **zero warnings**.
- No sounds.
- Camera data stays local. A gesture only ever sees normalized hand keypoints, never an image.
- Don't remove or change an existing gesture's behavior in the same PR as a new one.

## 1. Write the plugin

```swift
import CoreGraphics
import Foundation

/// One line: what the user does, and what happens.
public struct ThumbsUpGesture: WandGesturePlugin {
    public let id = "thumbsUp"      // unique; registering the same id replaces the old plugin
    public let priority = 40        // higher runs first; an engaged plugin suppresses lower ones
    private var since: TimeInterval?

    public init() {}

    public mutating func reset() { since = nil }

    public mutating func update(_ input: GestureInput) -> GestureOutput {
        // Always use input.now, never the system clock.
        guard !input.isSuppressed, input.mode == .normal,
              let hand = input.primary, hand.stablePosture == .other     // pick your own condition
        else { since = nil; return .idle }
        since = since ?? input.now
        if input.now - since! >= 0.5 {
            since = nil
            return GestureOutput(commands: [.palmSwipe(.left)])          // emit a standard WandCommand
        }
        return .idle
    }
}
```

What you get in `GestureInput` (all coordinates are "user view space": origin top-left, x grows toward the user's right, range 0...1):

| Field | Meaning |
| --- | --- |
| `now` | Timestamp in seconds. |
| `primary` / `secondary` | `GestureHand`: the raw `observation` (posture, palm center, fingertip, confidence), the debounced `stablePosture`, and `keyJointsClear`. |
| `isUncertain` | The camera sees a hand but confidence is low. Hold your state; don't fire. |
| `twoHandEnabled`, `penMode` | User settings. |
| `mode` | `.normal`, or `.overview` / `.palette` while a picker is open. Most gestures should do nothing outside `.normal`. |
| `isSuppressed` | A higher-priority plugin is engaged. End any in-progress state and emit nothing. |
| `quietUntil` | Just released a window: hold off one-shot gestures until this time. |

Output a `WandCommand` for what happened. If your gesture needs a new command, add a case to `WandCommand` in `WandGesturePlugin.swift` and handle it in `HandCoordinator.handle(_:fused:now:)` in the Mac app; keep that part small and say why in the PR.

Return `engaged: true` while your gesture is in progress (for example while dragging), so lower-priority gestures pause instead of fighting you.

## 2. Register it

Add it to `GestureEngine.goldenFour()` (built-ins), or at runtime:

```swift
var engine = GestureEngine()
engine.register(ThumbsUpGesture())
```

## 3. Test it

Add a test file in `Packages/WandDoCore/Tests/WandDoCoreTests/`. `HandTestSupport.swift` has the helpers: `palmHand(_:at:)` builds a hand, and `EngineRunner` feeds the engine at 30 Hz with fake time.

```swift
@Test func holdingForHalfASecondFires() {
    var r = EngineRunner(plugins: [ThumbsUpGesture()])
    r.run(0.3, palmHand(.other, at: CGPoint(x: 0.5, y: 0.4)))
    #expect(!r.commands.contains { $0.isSwipe })     // too early
    r.run(0.5, palmHand(.other, at: CGPoint(x: 0.5, y: 0.4)))
    #expect(r.commands.contains { $0.isSwipe })
}
```

Cover at least: it fires when it should, it does **not** fire for near-misses (too slow, wrong posture, hand missing), and it resets cleanly when suppressed.

> Swift Testing note: `#expect` can't call a `mutating` method directly. Put the call in a `let` first.

## 4. Check before you open the PR

```bash
cd Packages/WandDoCore && swift test        # all tests pass, 0 warnings
xcodebuild -project Apps/WandDoMac/WandDoMac.xcodeproj -scheme WandDoMac -configuration Debug build
```

In the PR description, say what the gesture is for, which postures and timings it uses, how it avoids clashing with the Golden Four, and whether you tried it on a real camera (tests are not a substitute for how it feels).
