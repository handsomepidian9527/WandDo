<div align="center">

# WandDo

**免買觸控螢幕 MacBook。在空中揮動你的手——或 Apple Pencil Pro——指揮 Mac 視窗，同時讓 iPad 成為真正的第二塊延伸螢幕。**

*Wand + Do（諧音「wanna do」，想到就施法做到）*

[English](README.md) · [繁體中文](README.zh-TW.md)

</div>

---

![WandDo 桌面架構示意](docs/references/wanddo_01_desk_setup.jpg)

**第二螢幕雙路線：** 建議從 macOS 控制中心開啟原生 Sidecar，將 iPad 作為延伸螢幕，WandDo 可直接跨螢幕操作；也可選用 WandDoPad，使用自訂串流與雙鏡頭輔助。Sidecar 的延遲會因連線狀況而異。

**未來規劃：** 最小化實作不受方向限制的 Apple Pencil Pro 物件與軌跡追蹤，以及筆桿觸覺回饋。

## 為什麼要做 WandDo？

巧控板的手勢很好用：拖曳、快揮、五指張開、橫掃切換桌面。但它們只能在巧控板上做。Mac 沒有觸控螢幕，蘋果的 Sidecar 也把 **Apple Pencil Pro 最迷人的硬體能力**（捏筆桿震動 Squeeze、懸浮與轉筆）鎖在 macOS 視窗管理之外；而硬逼自己把手懸在平板玻璃上方 1 公分處揮動，也不像在揮魔杖。

**WandDo** 用 **100% Apple 官方公開 API**，把巧控板的空間操作搬到空中：

1. **隔空巧控板，不用買觸控螢幕的 MacBook。** Mac 的鏡頭用官方 `Vision` 框架在**本機**追蹤你的手。單手舉起，半透明的**魔法光球**就跟著你的手；**握拳或捏合並按住**抓起視窗、移動就是拖曳、**張開手**放下，放手時帶點速度還能順勢貼齊半屏、最大化、最小化或拋到另一個螢幕。單手、雙手都行。
2. **混搭 Apple Pencil Pro**：在空中捏一下 Apple Pencil Pro 筆身就能抓取視窗，並有真實的筆身震動，和純手勢路徑並存。iPad 同時是低延遲的 **60 fps 延伸螢幕**（`ScreenCaptureKit` + `VideoToolbox` H.264）。
3. **外掛式手勢，歡迎發 PR**：每個手勢是純邏輯套件 `WandDoCore` 裡的一個獨立 Swift 檔，實作 `WandGesturePlugin`，用假時間寫單元測試。內建的「黃金 4 式」就是這樣寫成的。見 [CONTRIBUTING.md](CONTRIBUTING.md)。
4. **本機人臉防護**：畫面沒人、有多人、或你把頭轉得太開時，手勢自動暫停；也可以選擇只接受「你本人」。全部離線運算、不保存任何照片。它是降低旁人誤用的輔助，**不是安全鎖**（細節見下）。
5. **雙鏡頭解決斜擺死角**：Mac 斜著擺、鏡頭看不全時，iPad 的前鏡頭可以補上第二個視角。兩端用 Vision 判斷面向。iPad 傳給 Mac 的是手部與面向摘要、畫面比例，不含鏡頭影像。

![Mac 端動眼式魔法光球與視窗高亮](docs/references/wanddo_02_magic_orb.jpg)

## 核心體驗：黃金 4 式
| 式 | 手勢 | 效果 |
| --- | --- | --- |
| ① 瞄準 | 單手自然舉進上方有效區（姿勢穩定後約 0.04 秒） | 光球浮現、跟著手掌移動，並柔和吸附高亮視窗。不需要特殊手型。 |
| ② 抓著拖、鬆手放 | **握拳或捏合並按住** → 移動 → **張開手** | 抓住高亮的視窗、拖著走、張手放下。張手前帶著速度＝左／右半屏、最大化、最小化，朝相鄰螢幕＝拋飛。0.15 秒姿勢漏判寬限：鏡頭漏判一格不會掉鎖。 |
| ③ 雙手拉合 | 雙手都**握拳或捏合**（先後不拘），拉開／合攏 | 縮放雙手所在的視窗，不用先抓取。拉很大放開＝最大化，縮很小放開＝最小化。 |
| ③ 雙手外撥 | 雙手**張掌**，快速向外一撥 | 視窗散開（Mission Control）。之後單手指向、握拳或捏合選取，快速橫拂取消。 |
| ④ 單掌橫拂 | 單手**張掌**，快速往左或往右 | 切換桌面，或把視窗掃向相鄰螢幕（可設定）。 |
| Pencil Pro | 在空中**捏筆身（Squeeze）** | 抓取與放開，有震動回饋；手只負責帶著視窗移動。 |

幾個很重要的細節：

- **抓取很「黏」。** 視窗一旦抓住，手被遮住或移出鏡頭 1.5 秒內，絕對不會放下。
- **原生全螢幕視窗照樣能動。** WandDo 會先退出全螢幕、等動畫結束，再搬移視窗。
- **右手、左手、或雙手。** 左右手過濾很嚴格，兩隻手不會搶同一顆光球。
- **不怕鍵盤誤觸。** 可以設定忽略區（預設忽略鏡頭畫面下方 46%），區內的手完全不算——你打字的手不會被當成手勢。
- **握著 Pencil？** 切到「自由指向／持筆」模式。握筆的手看起來就像捏合或握拳，所以這個模式停用純手勢抓取，改由 Pencil 的 Squeeze 負責抓取。
- **人臉防護（本機）。** 基礎防護預設開啟：沒有臉、兩張以上的臉、或頭轉角超過約 ±45°，就暫停手勢並告訴你原因。進階「只接受我本人」會用 Vision 的 `VNFeaturePrintObservation` 比對你註冊的三個角度，特徵向量**只存在 macOS Keychain**（不是照片，不進 UserDefaults 或檔案），並有「一鍵永久清除」。**誠實的限制**：特徵向量是一般影像的相似度，不是人臉身分辨識，擋不住照片，也可能把長得像的人當成你。請當成防誤用，不要當成安全鎖。

- **iPad 真正的第二塊螢幕**：低延遲硬體編碼的 H.264，走區域網路（iPad 端以 `AVSampleBufferDisplayLayer` 顯示）。

- **內建雙魔法皮膚**：可在 Mac 主控台一鍵切換 **微魔法深空（Arcane Dark）** 與 **星辰奇幻（Starlight Fantasy）**，即時同步至 iPad，並完整遵守系統「減少動態效果」。

- **100% 本機離線、只用公開 API（唯一的選用例外）**：所有鏡頭辨識與畫面串流皆留在你的裝置與區域網路內，不上傳雲端、零追蹤。唯一的例外是主控台的「建立 iPad 專用延伸虛擬螢幕」（預設關閉）：它在單一檔案內透過 Objective-C 執行階段使用系統私有的 `CGVirtualDisplay`，macOS 若移除它只會顯示錯誤、不影響其他功能。授權與來源見 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。鏡頭只在你打開時才會運作。

![Apple Pencil Pro 手勢互動流程](docs/references/wanddo_03_gestures.jpg)

> **誠實聲明：** 手勢功能是 v0.3.0 的新功能，黃金 4 式重構是 v0.4.0（v1.0 候選版）。門檻、平滑度與忽略區都是合理的起始值，但每張桌子、每種光線、每個鏡頭角度都不一樣——請預期要在主控台微調。歡迎附上你的環境回報問題。

> 想先預覽兩套視覺皮膚？直接用瀏覽器打開 [`docs/references/wanddo_style_concept.html`](docs/references/wanddo_style_concept.html)。

## 系統需求

- **Mac**：macOS 14.0 以上（建議 Apple Silicon，以獲得硬體 H.264 編碼與較順的 Vision 手部追蹤）

- **iPad**：iPadOS 17.5 以上並搭配 **Apple Pencil Pro**（用於 Squeeze 與震動）。只用手勢的話不需要 Pencil。

- **開發環境**：Xcode 16 以上（Swift 6）與免費 Apple ID 帳號（用來簽章安裝到自己的 iPad）

- **單螢幕 Mac 選配**：沒有實體外接螢幕時，可搭配 [BetterDisplay](https://github.com/waydabber/BetterDisplay) 建立免費虛擬副螢幕

- WandDo 透過區域網路連線，並啟用 Apple 的點對點（Peer-to-Peer）網路參數。Wi-Fi、USB 網路或點對點連線的實際延遲目前還沒有量測過。

## 快速開始

```bash
git clone https://github.com/handsomepidian9527/WandDo.git
cd WandDo
```

1. **啟動 Mac 端（`WandDoMac`）**：

   - 用 Xcode 開啟 `Apps/WandDoMac/WandDoMac.xcodeproj`，於 *Signing & Capabilities* 選擇自己的 **Team** 與專屬 **Bundle Identifier** 後按下 **Run**。

   - 在 **WandDo 主控台視窗** 中開啟 **輔助使用**、**螢幕錄影** 與 **相機** 權限，再打開「鏡頭魔杖追蹤」。

2. **安裝 iPad 端（`WandDoPad`）**：

   - 開啟 `Apps/WandDoPad/WandDoPad.xcodeproj`，設定 Team 與 Bundle Identifier，將開啟「開發者模式」的 iPad 接上 Mac 後按下 **Run**。

3. **連線開玩**：

   - 在 iPad 點選這台 Mac「連線」，於 Mac 上按下「允許並記住」即可開始揮舞魔杖。

4. **選配：加上 iPad 的鏡頭**：在 WandDoPad 串流畫面右上角打開前鏡頭（預設關閉），再看 Mac 主控台的「iPad 鏡頭協作」是否顯示收到資料。

*（跑共用核心測試：`cd Packages/WandDoCore && swift test`）*

手勢細節、手部模式、權限、配對與安全模型、BetterDisplay 虛擬螢幕教學與已知限制，請見[詳細指南](docs/GUIDE.zh-TW.md)。

## 專案架構

```text
WandDo/
├── Packages/WandDoCore/   # 跨平台 Swift 6 共用核心：協定、手勢引擎、雙鏡頭融合、幾何、Framer 與單元測試
├── Apps/WandDoMac/        # macOS App：Vision 手部追蹤、AX 視窗引擎、魔法光球覆蓋層、SCStream 串流與主控台
└── Apps/WandDoPad/        # iPadOS 17.5+ App：AVSampleBufferDisplayLayer 延伸螢幕、Pencil Pro 互動引擎、前鏡頭協作、HUD
```

## 開發路線圖

- **v0.1.0** — Mac ↔ iPad 60fps 延伸螢幕串流、雙主題魔法光球覆蓋層、TOFU 配對、AX 視窗控制

- **v0.2.0** — Mac 本機鏡頭魔杖偵測、空中 Squeeze 鎖定、自由拖曳視窗、可見 Mac 主控台視窗

- **v0.3.0** — 雙指瞄準、捏合＋Pencil Squeeze 混合鎖定與 1.5 秒遮蔽寬限、巧控板空間手勢（Mission Control、切桌面、原生全螢幕處理）、慣用手過濾、雙手縮放、鍵盤區忽略區、Mac＋iPad 雙鏡頭融合

- **v0.4.0**（目前版本，v1.0-rc）— 黃金 4 式（自然舉手瞄準、按住抓著拖與甩出、雙手拉合、單掌橫拂）改為 `WandGesturePlugin` 外掛、本機人臉防護、雙手追蹤身分維持、總覽挑選、Safari 分頁操作、瞄準與快揮精準度修正。哪些已在實機驗證、哪些還沒，請看指南。
- **v0.5.0** — Apple Pencil Pro Barrel Roll 轉筆縮放／切換視窗、TLS-PSK 加密配對、自訂排版與 Homebrew Cask 發佈

## 授權

本專案採用 MIT License，詳見 [LICENSE](LICENSE)。
