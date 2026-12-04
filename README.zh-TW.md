<div align="center">

# WandDo

**把 Apple Pencil Pro 變成指揮 Mac 視窗的魔法棒——同時讓你的 iPad 成為真正的第二塊延伸螢幕。**

*Wand + Do（諧音「wanna do」，想到就施法做到）*

[English](README.md) · [繁體中文](README.zh-TW.md)

</div>

---

![WandDo 桌面架構示意](docs/references/wanddo_01_desk_setup.jpg)

## 為什麼要做 WandDo？

蘋果自家的 Sidecar 雖然能把 iPad 變成延伸螢幕，但卻把 **Apple Pencil Pro 最迷人的硬體能力**（捏筆桿震動 Squeeze、懸浮與轉筆）全部鎖在門外；而如果硬逼自己把手懸在平板玻璃上方 1 公分處揮動，其實既緊繃又不好甩。

**WandDo** 用 **100% Apple 官方公開 API** 把兩件事合而為一：

1. **全懸空空間瞄準（本機鏡頭 Vision 追蹤）**：在 Mac 前方自在揮動你握著的 Apple Pencil Pro，Mac 前置鏡頭會用官方 `Vision` 框架在**本機離線**偵測位置，讓螢幕浮現一顆類似 Apple 動眼追蹤的半透明 **魔法光球（Magic Orb）**。

2. **空中捏桿震動 ＋ 真・iPad 延伸螢幕**：iPad 全螢幕低延遲顯示 Mac 延伸畫面（`ScreenCaptureKit` + `VideoToolbox` H.264 60fps 硬編硬解），同時透過藍牙把 Apple Pencil Pro 的**離屏空中 Squeeze 與筆身震動**即時送回 Mac。

光球瞄準、空中輕捏鎖定視窗，慢慢移就能自由換位置，快速一揮就能貼齊半屏或直接把視窗拋飛到 iPad 副螢幕上。

![Mac 端動眼式魔法光球與視窗高亮](docs/references/wanddo_02_magic_orb.jpg)

## 核心體驗

- **全懸空魔杖瞄準**：Mac 本機 `AVFoundation` + `Vision` 即時驅動動眼式魔法光球，不強迫手貼在平板 1 公分內懸浮（同時保留 iPad 觸碰玻璃與選配懸浮模式）。

- **空中輕捏鎖定（附筆身震動）**：對準視窗輕捏一下 Apple Pencil Pro 筆桿（Toggle 鎖定），筆身立刻給予實體觸覺回饋。

- **拖曳、排版、跨屏拋飛一次搞定**：

  - 鎖定後平緩移動 → 自由拖曳視窗到任意位置。

  - 往左／右／上／下快揮 → 左半屏、右半屏、最大化、最小化。

  - 朝副螢幕方向一甩 → 直接把視窗**拋飛（Cast）**到 iPad 延伸螢幕或甩回 Mac 主螢幕。

- **iPad 真正的第二塊螢幕**：支援 USB-C 傳輸線（延遲最低並同時充電）、區網 Wi-Fi 與 Apple 點對點 AWDL 直連。

- **內建雙魔法皮膚**：可在 Mac 主控台一鍵切換 **微魔法深空（Arcane Dark）** 與 **星辰奇幻（Starlight Fantasy）**，即時同步至 iPad，並完整遵守系統「減少動態效果」。

- **100% 本機離線、零私有 API**：所有鏡頭辨識與畫面串流皆留在你的裝置與區域網路內，不上傳雲端、零追蹤。

![Apple Pencil Pro 手勢互動流程](docs/references/wanddo_03_gestures.jpg)

> 想先預覽兩套視覺皮膚？直接用瀏覽器打開 [`docs/references/wanddo_style_concept.html`](docs/references/wanddo_style_concept.html)。

## 系統需求

- **Mac**：macOS 14.0 以上（建議 Apple Silicon，以獲得硬體 H.264 編碼與神經網路引擎推論效能）

- **iPad**：iPadOS 17.5 以上並搭配 **Apple Pencil Pro**

- **開發環境**：Xcode 16 以上（Swift 6）與免費 Apple ID 帳號（用來簽章安裝到自己的 iPad）

- **單螢幕 Mac 選配**：沒有實體外接螢幕時，可搭配 [BetterDisplay](https://github.com/waydabber/BetterDisplay) 建立免費虛擬副螢幕

## 快速開始

```bash
git clone https://github.com/handsomepidian9527/WandDo.git
cd WandDo
```

1. **啟動 Mac 端（`WandDoMac`）**：

   - 用 Xcode 開啟 `Apps/WandDoMac/WandDoMac.xcodeproj`，於 *Signing & Capabilities* 選擇自己的 **Team** 與專屬 **Bundle Identifier** 後按下 **Run**。

   - 在啟動後的 **WandDo 主控台視窗** 中依指引開啟 **輔助使用**、**螢幕錄影** 與 **相機** 權限。

2. **安裝 iPad 端（`WandDoPad`）**：

   - 開啟 `Apps/WandDoPad/WandDoPad.xcodeproj`，設定 Team 與 Bundle Identifier，將開啟「開發者模式」的 iPad 接上 Mac 後按下 **Run**。

3. **連線開玩**：

   - 在 iPad 點選這台 Mac「連線」，於 Mac 上按下「允許並記住」即可開始揮舞魔杖。

*（跑共用核心測試：`cd Packages/WandDoCore && swift test`）*

權限細節、配對與安全模型、BetterDisplay 虛擬螢幕教學與已知限制，請見[詳細指南](docs/GUIDE.zh-TW.md)。

## 專案架構

```text
WandDo/
├── Packages/WandDoCore/   # 跨平台 Swift 6 共用核心：協定、Quartz 幾何、快甩分類器、Framer 與單元測試
├── Apps/WandDoMac/        # macOS App：Vision 鏡頭魔杖追蹤、AX 視窗引擎、魔法光球覆蓋層、SCStream 串流與主控台
└── Apps/WandDoPad/        # iPadOS 17.5+ App：AVSampleBufferDisplayLayer 延伸螢幕、Pencil Pro 互動引擎、HUD
```

## 開發路線圖

- **v0.1.0** — Mac ↔ iPad 60fps 延伸螢幕串流、雙主題魔法光球覆蓋層、TOFU 配對、AX 視窗控制

- **v0.2.0** *（目前版本）* — Mac 本機鏡頭全懸空魔杖偵測、空中 Squeeze 鎖定、自由拖曳視窗、可見 Mac 主控台視窗

- **v0.3.0** — Apple Pencil Pro Barrel Roll 轉筆縮放／切換視窗、TLS-PSK 加密配對、自訂排版與 Homebrew Cask 發佈

## 授權

本專案採用 MIT License，詳見 [LICENSE](LICENSE)。
