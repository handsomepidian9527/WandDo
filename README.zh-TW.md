<div align="center">

# WandDo

**免買觸控螢幕 MacBook。隔空揮手或使用 Apple Pencil Pro 指揮 Mac 視窗，同時讓 iPad 成為真正的延伸第二螢幕。**

*Wand + Do（諧音「wanna do」，想到就做到）*

[English](README.md) · [繁體中文](README.zh-TW.md)

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-111827?style=flat-square&logo=apple&logoColor=white)
![iPadOS 17.5+](https://img.shields.io/badge/iPadOS-17.5%2B-111827?style=flat-square&logo=ipad&logoColor=white)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white)
![License: MIT](https://img.shields.io/badge/License-MIT-2563EB?style=flat-square)

</div>

---

<!-- DEMO_MEDIA_START -->
<div align="center">

![WandDo 桌面架構示意](docs/references/wanddo_01_desk_setup.jpg)

*預留位置 — 下一步將放入跨螢幕隔空拖曳實機 Demo 影片 / GIF。*

</div>
<!-- DEMO_MEDIA_END -->

## 核心亮點

- **隔空跨螢幕拖曳（Mac ↔ iPad）** — 舉手召喚**魔法光球**，握拳或捏合抓住視窗，直接拖過邊界放進 iPad 獨立延伸桌面。
- **內建一鍵虛擬延伸螢幕（選用）** — 在 Mac 主控台打開開關，即可為 `WandDoPad` 建立 `1194×834@2x`（`60 Hz`）獨立延伸顯示器，走 `ScreenCaptureKit` + H.264 區域網路串流，免裝第三方虛擬螢幕工具（仍相容 BetterDisplay 與 Sidecar）。
- **雙鏡頭權重接力與防誤觸** — 依「主手居中度」與「光球所在螢幕」權重平滑接力切換鏡頭（建議將 Mac 與 iPad **平行並排擺放**）；內建 `46%` 桌面鍵盤忽略區與揉眼睛／臉部重疊過濾。
- **100% 本機運算、外掛化架構** — `Vision` 手勢追蹤與區網串流全程留在裝置端、零雲端上傳；每個手勢都是 `WandDoCore` 裡獨立的 `WandGesturePlugin`（含 `372` 項單元測試）。

## 手勢速查

| 手勢 | 動作 | 效果 |
| --- | --- | --- |
| **① 瞄準** | 單手舉進上方有效區（約 `0.04 秒`） | 魔法光球浮現並跟隨手掌，柔和吸附高亮下方視窗。 |
| **② 抓拖跨屏** | **握拳或捏合按住** → 移動 → **張開手** | 抓住視窗跨螢幕拖曳（`1.5 秒` 遮蔽寬限）。跨屏拖至另一螢幕放手會直接穩穩放下；同螢幕帶速度放手則貼半屏、最大化、最小化或拋向鄰屏。 |
| **③ 雙手縮放** | 雙手**握拳或捏合**，拉開／合攏 | 免先抓取直接縮放視窗（拉很大放開＝最大化，縮很小＝最小化）。 |
| **③ 雙手外撥** | 雙手**張掌**，快速向外一撥 | 叫出 Mission Control；單手指向握拳選取，快拂取消。 |
| **Pencil Pro** | 空中**輕捏筆身（Squeeze）** | 帶震動回饋抓取／放開視窗，手掌負責帶著移動。（持筆模式會停用純手勢抓取以免衝突。） |
| **④ 單掌橫拂** | `⏸️ 目前暫停（Known Issue）` | 已保留 `WandDoCore` 程式碼與單元測試，預設停用以避免干擾一般瞄準與跨屏移動，歡迎 PR 協作優化。 |

<div align="center">

![Mac 端魔法光球與視窗高亮](docs/references/wanddo_02_magic_orb.jpg)

</div>

<details>
<summary><strong>隱私防護、雙主題視覺與私有 API 誠實說明</strong></summary>

- **零雲端、本機人臉防護**：影像與追蹤資料完全不離開本機與區域網路。基礎防護在無人、多人或轉頭超過 `~±45°` 時自動暫停手勢；選配「僅限本人」會以 `VNFeaturePrintObservation` 比對註冊角度，特徵僅存於 **macOS Keychain** 並支援一鍵清除（定位為防誤觸輔助，非安全鎖）。
- **公開 Apple API ＋ 1 項選用例外**：`WandDoPad` 與 Mac 端手勢追蹤、串流（`SCStream` / `VideoToolbox`）、`AXUIElement` 視窗引擎全數採用 **Apple 公開 API**；唯一例外是預設關閉的 Mac 端「內建 iPad 專用延伸虛擬螢幕」，於單一檔案 [`VirtualDisplayService.swift`](Apps/WandDoMac/Sources/Display/VirtualDisplayService.swift) 透過 Objective-C runtime 呼叫 `CGVirtualDisplay`，若系統不支援會優雅回報錯誤，不影響其餘功能。
- **雙魔法主題**：內建 **微魔法深空（Arcane Dark）** 與 **星辰奇幻（Starlight Fantasy）**，支援系統「減少動態效果」，可直接以瀏覽器預覽 [`docs/references/wanddo_style_concept.html`](docs/references/wanddo_style_concept.html)。
- **連線延遲說明**：已啟用點對點低延遲網路參數（`TCP_NODELAY`），但 Wi-Fi 與 USB 實測延遲數據尚未正式量測。

</details>

## 快速開始

**系統需求：** macOS `14.0+`（建議 Apple Silicon）、iPadOS `17.5+`（Apple Pencil Pro 為選配）、Xcode `16+`（`Swift 6`）與免費 Apple ID（簽章安裝至個人 iPad）。

```bash
git clone https://github.com/handsomepidian9527/WandDo.git
cd WandDo
```

1. **啟動 Mac 端（`WandDoMac`）**：用 Xcode 開啟 `Apps/WandDoMac/WandDoMac.xcodeproj`，設定 Team 與 Bundle ID 後執行 **Run**；依序授予 **輔助使用**、**螢幕錄影**、**相機**權限，打開「鏡頭魔杖追蹤」，並可視需要開啟「**建立 iPad 專用延伸虛擬螢幕**」。
2. **安裝 iPad 端（`WandDoPad`）**：開啟 `Apps/WandDoPad/WandDoPad.xcodeproj` 安裝到 iPad，點選 Mac 配對。建議將 Mac 與 iPad **平行並排擺放**，並可打開 iPad 串流畫面右上角的前鏡頭進行雙鏡頭協作。
3. **執行核心單元測試**：`cd Packages/WandDoCore && swift test`（共 `372` 項測試、`57` 組套件）。

完整手勢細節、權限排錯、BetterDisplay 教學與已知限制，請見 [詳細指南](docs/GUIDE.zh-TW.md) 與 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 專案架構

```text
WandDo/
├── Packages/WandDoCore/   # Swift 6 純邏輯核心：協定、黃金 4 式外掛、雙鏡頭融合、幾何與 372 項單元測試
├── Apps/WandDoMac/        # macOS App：Vision 手部追蹤、AX 視窗引擎、魔法光球、SCStream 與虛擬螢幕服務
└── Apps/WandDoPad/        # iPadOS 17.5+ App：AVSampleBufferDisplayLayer 延伸螢幕、Pencil Pro 引擎與前鏡頭協作
```

## 開發路線圖

- **v0.1.0 – v0.4.0** — `60 fps` Mac ↔ iPad 串流、魔法光球雙皮膚、TOFU 配對、AX 視窗控制、黃金 4 式外掛化、本機人臉防護與 Safari 分頁操作。
- **v0.5.x *(目前版本)*** — 內建 `CGVirtualDisplay` 一鍵虛擬延伸螢幕、雙鏡頭權重接力（光球位置＋主手居中度）、揉眼睛／`46%` 桌面防誤觸、跨屏放手防彈回、邊緣貼齊預覽與 Sidecar 相容；單掌橫拂暫停並留存 Issue。
- **下一步** — 接回並強化 **Apple Pencil Pro**（不受方向限制的追蹤、Barrel Roll 與觸覺回饋）、單掌橫拂體驗重構、TLS-PSK 加密配對與 Homebrew Cask 發佈。

## 已知問題（Known Issues）

- **單掌橫拂（④ Palm Swipe）**：預設暫停，避免與一般瞄準及跨屏移動衝突。
- **重開需重新授權權限**：重開 App（或重編安裝）後，macOS 可能會要求重新開啟權限。
- **強光環境下 iPad Air 鏡頭追蹤不穩**：環境光強烈時，iPad Air 鏡頭較難穩定收入手部；手部靜止、未操作或張開時可能漏檢或出現多偵測。
- **旁人面向平板時偵測卡住**：有他人在旁並面向 iPad 鏡頭時，系統會卡住並停止偵測使用者的手。
- **雙手放大縮小不穩定**：雙手縮放（Two-Hand Resize）在實機操作時表現不穩定。

## 致謝

- 虛擬螢幕執行階段介面參考 [KhaosT/CGVirtualDisplay](https://github.com/KhaosT/CGVirtualDisplay)（`Apache-2.0`）與 [Stengo/DeskPad](https://github.com/Stengo/DeskPad)（`MIT`）。本專案未包含任何 GPL 程式碼，詳見 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

## 授權

本專案採用 MIT License，詳見 [LICENSE](LICENSE)。
