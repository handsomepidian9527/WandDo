# WandDo

把 iPad 變成 Mac 的延伸螢幕，並用 Apple Pencil Pro 以「懸浮瞄準 → 捏起抓取 → 快甩排版 / 拋到另一個螢幕」控制視窗。

> 開發中。完整說明（含 BetterDisplay 虛擬螢幕測試教學）將在 Phase 4 補上。

## Monorepo 結構

| 路徑 | 內容 |
| --- | --- |
| `Packages/WandDoCore` | 跨平台共用 Swift Package：協定模型、雙主題、Quartz 座標、Flick/Cast 判定、`NWProtocolFramer` |
| `Apps/WandDoMac` | macOS MenuBar App（Phase 2、3） |
| `Apps/WandDoPad` | iPadOS App（Phase 3、4） |

## 授權

MIT License，見 `LICENSE`。
