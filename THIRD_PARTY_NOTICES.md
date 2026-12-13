# Third-party notices

## Virtual display interface (CGVirtualDisplay)

`Apps/WandDoMac/Sources/Display/VirtualDisplayService.swift` creates an extended virtual display through the
private `CGVirtualDisplay` classes. Apple publishes no SDK header for them, so the class and method names and the
way to configure them (descriptor → display → settings with modes and `hiDPI`) were taken from two open-source
references. WandDo reaches the classes through the Objective-C runtime in one Swift file; **no source code was copied** from either project.

- **KhaosT/CGVirtualDisplay** — <https://github.com/KhaosT/CGVirtualDisplay> — Apache License 2.0
  (interface declarations in `CGVirtualDisplayPrivate.h`).
- **Stengo/DeskPad** — <https://github.com/Stengo/DeskPad> — MIT License
  (approach: virtual display captured as a normal extended display).

Apache-2.0 text: <https://www.apache.org/licenses/LICENSE-2.0> · MIT text: <https://opensource.org/license/mit>

Note: `CGVirtualDisplay` is a private, undocumented interface. It can change or disappear in any macOS update.
WandDo checks that every class and method exists before using it and reports an error instead of crashing.
No GPL-licensed code is used anywhere in this project.
