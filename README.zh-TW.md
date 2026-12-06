<div align="center">

# WandDo

**免買觸控螢幕 MacBook。在空中揮動你的手——或 Apple Pencil Pro——指揮 Mac 視窗，同時讓 iPad 成為真正的第二塊延伸螢幕。**

*Wand + Do（諧音「wanna do」，想到就施法做到）*

[English](README.md) · [繁體中文](README.zh-TW.md)

</div>

---

![WandDo 桌面架構示意](docs/references/wanddo_01_desk_setup.jpg)

## 為什麼要做 WandDo？

巧控板的手勢很好用：拖曳、快揮、五指張開、橫掃切換桌面。但它們只能在巧控板上做。Mac 沒有觸控螢幕，蘋果的 Sidecar 也把 **Apple Pencil Pro 最迷人的硬體能力**（捏筆桿震動 Squeeze、懸浮與轉筆）鎖在 macOS 視窗管理之外；而硬逼自己把手懸在平板玻璃上方 1 公分處揮動，也不像在揮魔杖。

**WandDo** 用 **100% Apple 官方公開 API**，把巧控板的空間操作搬到空中：

1. **鋼鐵人式純手勢**：Mac 的鏡頭用官方 `Vision` 框架在**本機**追蹤你的手。比出劍指，半透明的**魔法光球**就跟著你的手；捏合抓起視窗、移動就是拖曳、快揮就貼齊半屏或拋到另一個螢幕。單手、雙手都行。

2. **混搭 Apple Pencil Pro**：在空中捏一下 Apple Pencil Pro 筆身就能鎖定視窗，並且有真實的筆身震動——可以取代捏合，也可以和捏合混著用。iPad 同時是低延遲的 **60 fps 延伸螢幕**（`ScreenCaptureKit` + `VideoToolbox` H.264）。

3. **雙鏡頭解決斜擺死角**：Mac 斜著擺、鏡頭看不全時，iPad 的前鏡頭可以補上第二個視角，哪一端看得更清楚，光球就由哪一端接手。網路上傳的只有輕量的手部關鍵點，絕不傳影像。

![Mac 端動眼式魔法光球與視窗高亮](docs/references/wanddo_02_magic_orb.jpg)

## 核心體驗

| 手勢 | 效果 |
| --- | --- |
| **雙指併攏**（食指＋中指伸直，其餘收起） | 移動魔法光球。打字、托下巴、喝水都不會喚醒它。 |
| **捏合**（拇指＋食指）或 **Pencil Squeeze** | 鎖定光球下的視窗。 |
| 鎖定後慢慢移動 | 拖曳視窗到任何地方，包含另一個螢幕。 |
| 鎖定後往左／右／上／下快揮 | 貼左半屏、右半屏、最大化、最小化。 |
| 朝另一個螢幕的方向快揮 | **拋飛（Cast）**視窗到那個螢幕（iPad，或甩回 Mac）。 |
| 五指張開 · 再捏一次 · 再捏一次筆身 | 解鎖。 |
| 握拳後五指張開 | 視窗總覽（Mission Control）。用劍指指向視窗、捏合選取，張開手掌取消。 |
| 放開視窗、手放鬆，再五指張開停留約 0.7 秒 | 叫出浮動控制面板。指向項目、捏合確認，張開手掌關閉。 |
| 三指併攏，往左或往右橫揮 | 切換桌面（Spaces）。 |
| *雙手模式：* 抓住視窗，另一隻手入鏡，兩手都捏合（先後不拘）後拉開或靠攏 | 縮放抓住的視窗。放開任一手的捏合＝結束縮放、繼續拖曳；張開主手＝放下。另一隻手在畫面中時，再捏一次不會放開。 |
| *雙手模式：* 雙手張掌向外一推 | 視窗散開。 |

幾個很重要的細節：

- **鎖定很「黏」。** 視窗一旦鎖定，手被遮住或移出鏡頭 1.5 秒內，絕對不會取消鎖定。
- **原生全螢幕視窗照樣能動。** WandDo 會先退出全螢幕、等動畫結束，再搬移視窗。
- **右手、左手、或雙手。** 左右手過濾很嚴格，兩隻手不會搶同一顆光球。
- **不怕鍵盤誤觸。** 可以設定忽略區（預設忽略鏡頭畫面下方 25%），區內的手完全不算——你打字的手不會被當成手勢。
- **握著 Pencil？** 切到「自由指向／持筆」模式。握筆的手看起來就像在捏合，所以這個模式停用捏合，改由 Pencil 的 Squeeze 負責鎖定。

- **iPad 真正的第二塊螢幕**：低延遲硬體編碼的 H.264，走區域網路（iPad 端以 `AVSampleBufferDisplayLayer` 顯示）。

- **內建雙魔法皮膚**：可在 Mac 主控台一鍵切換 **微魔法深空（Arcane Dark）** 與 **星辰奇幻（Starlight Fantasy）**，即時同步至 iPad，並完整遵守系統「減少動態效果」。

- **100% 本機離線、零私有 API**：所有鏡頭辨識與畫面串流皆留在你的裝置與區域網路內，不上傳雲端、零追蹤。鏡頭只在你打開時才會運作。

![Apple Pencil Pro 手勢互動流程](docs/references/wanddo_03_gestures.jpg)

> **誠實聲明：** 手勢功能是 v0.3.0 的新功能。門檻、平滑度與忽略區都是合理的起始值，但每張桌子、每種光線、每個鏡頭角度都不一樣——請預期要在主控台微調。歡迎附上你的環境回報問題。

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

4. **選配：加上 iPad 的鏡頭**：在 iPad 的 HUD 打開「iPad 前鏡頭協作追蹤」（預設關閉）。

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

- **未發佈（下一版開發中）** — 總覽挑選、浮動面板、Safari 分頁操作、瞄準與快揮精準度修正（直線度與停頓檢查、指標死區、穩定目標、信心閘門）、畫面狀態提示、延伸桌面狀態檢查。哪些已在實機驗證、哪些還沒，請看指南。
- **v0.3.0** — 雙指瞄準、捏合＋Pencil Squeeze 混合鎖定與 1.5 秒遮蔽寬限、巧控板空間手勢（Mission Control、切桌面、原生全螢幕處理）、慣用手過濾、雙手縮放、鍵盤區忽略區、Mac＋iPad 雙鏡頭融合

- **v0.4.0** — Apple Pencil Pro Barrel Roll 轉筆縮放／切換視窗、TLS-PSK 加密配對、自訂排版與 Homebrew Cask 發佈

## 授權

本專案採用 MIT License，詳見 [LICENSE](LICENSE)。
