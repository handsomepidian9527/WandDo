# WandDo

**把 iPad 變成 Mac 的延伸螢幕，再用 Apple Pencil Pro 當魔杖：懸浮瞄準視窗、捏起抓取、快甩排版，或直接把視窗拋到另一個螢幕。**

WandDo（`wand` + `do`，諧音 *wanna do*）是開源的 Mac + iPad 組合。Mac 端把一個延伸顯示器低延遲串流到 iPad，iPad 端把 Apple Pencil Pro 的懸浮（Hover）與捏筆身（Squeeze）傳回 Mac，Mac 在螢幕上浮出一顆半透明的魔法光球與目標視窗的高亮外框。

![WandDo 桌面連線與硬體架構示意](docs/references/wanddo_01_desk_setup.jpg)

> 狀態：v0.1。Mac 端、iPad 端與整條影像管線已實作並在模擬器與本機驗證；**尚未在實體 Apple Pencil Pro 上做過手感調校**，見[已知限制](#已知限制)。

---

## 核心功能

![Mac 端魔法光球與視窗高亮](docs/references/wanddo_02_magic_orb.jpg)

- **延伸螢幕串流**：`ScreenCaptureKit` 擷取 → `VideoToolbox` H.264 硬體編碼（High Profile、零 B-frame、60 fps）→ iPad 以 `AVSampleBufferDisplayLayer` 硬解、立即顯示。
- **魔法光球與視窗高亮**：Mac 上的透明穿透覆蓋層，會一起被串流，所以 iPad 不需要另外繪製。筆離開感應區約 1 秒後自動淡出。
- **Pencil Pro 手勢**：

  ![Hover、Squeeze、Flick 三段式手勢](docs/references/wanddo_03_gestures.jpg)

  | 手勢 | 效果 |
  | --- | --- |
  | 懸浮（Hover） | 光球跟著筆尖，筆下的視窗亮起外框 |
  | 捏筆身（Squeeze） | 抓住目前的視窗，Pencil 筆身觸覺回饋 |
  | 往左／右快甩 | 視窗貼左半屏／右半屏 |
  | 往上／下快甩 | 最大化／最小化 |
  | 更快速地朝另一個螢幕甩 | 視窗拋到該螢幕（Cast），畫出流光弧線 |

- **快甩不怕斷訊**：Pencil Pro 的懸浮感應高度只有約 12 mm，快甩抬筆時 Hover 會中斷。WandDo 在捏住期間維護最近 100 ms 的速度緩衝區，即使 Hover 中斷，仍會依緩衝區判定 Flick 或 Cast。
- **兩種抓取模式**：*按住抓取*（放開時判定）與*點一下鎖定*（鎖定後快甩立即觸發，再捏一下取消）。
- **兩套主題**，在 Mac 選單切換，即時同步到 iPad：
  - 微光深空 `arcaneDark`：冰青 `#38BDF8` → 紫羅蘭 `#8B5CF6`，玻璃擬態。
  - 星辰奇幻 `starlightFantasy`：暖金 `#FBBF24` / `#FDE68A` → 幻紫 `#A855F7`，緩慢旋轉的虛線星環與星塵尾跡。
- **無障礙**：遵守系統「減少動態效果」（關閉星環旋轉與粒子，保留靜態發光）；設定頁文字對比度皆通過 WCAG AA（≥ 4.5:1）並有單元測試；互動元件皆有 Accessibility Label。
- **手感即時調校**：iPad 上的 HUD 有 Flick 與 Cast 速度滑桿，實機上直接微調。
- **100% 公開 API**：不使用任何私有 SPI。視窗以 `CGWindowListCopyWindowInfo` 與 Accessibility（`AXUIElement`）配對與控制。

互動式風格預覽：用瀏覽器開啟 [`docs/references/wanddo_style_concept.html`](docs/references/wanddo_style_concept.html)。

---

## 系統需求

| | 需求 |
| --- | --- |
| Mac | macOS 14.0 以上，Apple Silicon 建議（硬體 H.264 編碼） |
| iPad | iPadOS 17.5 以上。要使用 Squeeze 需要 **Apple Pencil Pro** 與支援它的 iPad（目前為 iPad Pro M4 以上、iPad Air M2 以上，實際相容性以 Apple 官方清單為準） |
| 網路 | Mac 與 iPad 在同一個區域網路。也支援點對點介面（AWDL） |
| 開發 | Xcode 16 以上（已用 Xcode 27 驗證）、Swift 6 |
| 其他 | Apple Developer 帳號（免費帳號即可）用來簽章並安裝到 iPad |

沒有實體副螢幕也能玩：用 [BetterDisplay](#用-betterdisplay-建立免費虛擬螢幕) 建立一個虛擬螢幕。

---

## 建置與執行

### 1. 取得原始碼

```bash
git clone <this-repo-url> WandDo
cd WandDo
```

### 2. 先跑測試（可選）

```bash
cd Packages/WandDoCore && swift test
```

### 3. 在 Mac 上執行 `WandDoMac`

1. 用 Xcode 開啟 `Apps/WandDoMac/WandDoMac.xcodeproj`。
2. 選 target **WandDoMac** → **Signing & Capabilities**：
   - 勾選 *Automatically manage signing*，**Team 選你自己的帳號**。
   - 把 **Bundle Identifier** 從 `dev.wanddo.mac` 改成你自己的（例如 `com.yourname.wanddo.mac`）。
3. 按 Run。選單列會出現魔杖圖示（App 沒有 Dock 圖示，這是正常的）。
4. 依畫面指引授權（見[權限說明](#權限說明)）。

> **為什麼一定要選自己的 Team？** 預設是 ad-hoc 簽章，每次重新建置系統都會視為不同的 App，「輔助使用」與「螢幕錄製」授權會失效，要重新勾選。使用固定的 Team 簽章可以避免。

先不接 iPad 也能試：選單 → **Debug 預覽模式**（見下方）。

### 4. 在 iPad 上執行 `WandDoPad`

1. 用 Xcode 開啟 `Apps/WandDoPad/WandDoPad.xcodeproj`。
2. 選 target **WandDoPad** → **Signing & Capabilities**，同樣選你的 Team，並把 Bundle Identifier 改成你自己的（例如 `com.yourname.wanddo.pad`）。
3. iPad 用線接上 Mac，並在 **設定 > 隱私權與安全性** 開啟**開發者模式**（第一次需要重新啟動）。
4. 在 Xcode 上方選擇你的 iPad，按 Run。
5. 第一次啟動會詢問「本地網路」權限，請選**允許**。

### 5. 第一次連線（核准）

1. 兩邊的 App 都開著，iPad 會列出「附近的 Mac」，點一下**連線**。
2. Mac 會跳出對話框：*允許「iPad」控制這台 Mac？*。確認是你的 iPad 後，按**允許並記住此裝置**。
   - 對話框的預設鍵是 Esc＝拒絕；「允許」沒有綁定 Return，避免你正在打字時誤觸。
3. 之後同一台 iPad 會自動連線，不需要再核准。要撤銷：Mac 選單 → **已信任的 iPad** → **忘記**。

### Debug 預覽模式（不需要 iPad）

Mac 選單 → **Debug 預覽模式**（或以 `--debug-preview` 參數啟動）。

- 滑鼠代替 Pencil 懸浮：光球跟著游標，游標下的視窗亮起外框。
- 面板上的按鈕代替 Squeeze 與四向快甩，可以切換主題、模擬「減少動態效果」。
- 走的是和 iPad 指令相同的程式路徑，可以先在這裡確認排版與權限都正常。
- Cast 需要兩個以上的螢幕。

---

## 用 BetterDisplay 建立免費虛擬螢幕

WandDo 串流的是 Mac 的一個**顯示器**。如果你沒有第二個實體螢幕，可以用 [BetterDisplay](https://github.com/waydabber/BetterDisplay) 建立虛擬螢幕。它是獨立的第三方 App，WandDo 不內含也不依賴它。

> 免費與付費的功能範圍以 [BetterDisplay 官方說明](https://github.com/waydabber/BetterDisplay) 為準。截至撰寫時，虛擬螢幕的基本功能對非商業用途免費，進階虛擬螢幕功能需要 Pro。介面文字可能隨版本改變，下面只描述步驟的意圖，具體選單請查官方 Guide。

1. **安裝**：從 [BetterDisplay 的 GitHub 頁面](https://github.com/waydabber/BetterDisplay)下載對應你 macOS 版本的版本，或 `brew install --cask betterdisplay`。
2. **建立虛擬螢幕**：開啟 BetterDisplay，在選單列圖示的選單裡新增一個 **Virtual Screen（虛擬螢幕）**。
3. **選擇解析度與比例**：讓虛擬螢幕的**長寬比與你的 iPad 一致**，畫面才會填滿而沒有黑邊。
   - 11 吋機種的長寬比約 1.44:1（例如 iPad Pro 2420×1668、iPad Air 2360×1640）。
   - 13 吋機種約 4:3（例如 iPad Pro 2752×2064、iPad Air 2732×2048）。
   - 你的機種的實際像素以 Apple 的規格頁為準。挑一個**同比例**的解析度即可，不必剛好等於原生像素。
   - 解析度越大，需要的頻寬與解碼力越高。WandDo 會把串流的長邊限制在 2880 像素。
4. **確認 Mac 認得它**：到 **系統設定 > 顯示器**，應該看到一個新的螢幕，可以拖動排列位置。
5. **在 WandDo 選它**：Mac 選單 → **串流目標顯示器**。有副螢幕或虛擬螢幕時，預設會自動選副螢幕；也可以手動指定。
6. **iPad 連線**，把視窗拖到那個螢幕就能在 iPad 上看到。

排列位置決定 **Cast 的方向**：虛擬螢幕放在主螢幕右邊，就是往右快甩；放在上方，就是往上快甩。

**測試 Cast**：在 Debug 預覽模式按「拋到另一個螢幕」，視窗會縮到放得下目標螢幕後置中（跨不同解析度移動時，WandDo 依 *縮小 → 移動 → 再設一次尺寸* 的順序操作，避免被系統鉗制）。

---

## 使用方式

連線後 iPad 會全螢幕顯示串流。畫面角落有一顆半透明狀態膠囊，平時自動淡出，點右上角即可展開：

- Mac 名稱、影像解析度與即時 FPS、目前主題。
- **抓取模式**：*按住抓取* 或 *點一下鎖定*。
- **Flick / Cast 速度門檻**滑桿（單位：點／秒）。預設 600 與 1800，只是起始值，請依你的手感調整，設定會保存。
- **要求畫面**（重新向 Mac 要一張完整畫面）、**中斷連線**。

Apple Pencil 的「捏」如果在 **設定 > Apple Pencil** 被設為忽略，App 收不到 Squeeze，畫面會出現不干擾的提示。

---

## 權限說明

| 權限 | 在哪 | 用途 |
| --- | --- | --- |
| 輔助使用（Accessibility） | Mac | 移動、縮放、最小化其他 App 的視窗 |
| 螢幕錄製（Screen Recording） | Mac | 擷取顯示器串流給 iPad。授權後要**重新啟動** WandDo 才會生效 |
| 本地網路 | Mac、iPad | Bonjour 探索與區網連線 |

- WandDo **關閉了 App Sandbox**（`LSUIElement`，選單列 App），因為控制其他 App 的視窗無法在沙盒內運作。
- 串流期間，macOS 會顯示螢幕錄製的系統指示。沒有任何 iPad 連線影像時，WandDo 不會擷取螢幕。
- 較新的 macOS 版本會定期詢問你是否繼續允許螢幕錄製，這是系統行為。

### 安全模型（v0.1）

- **首次連線核准（Trust-on-First-Use）**：iPad 會產生並保存一個 `clientId`。未核准前，Mac 會丟棄並斷線任何 `hover` / `grab` / `action`（含 Cast）/ `requestKeyframe`。
- **影像通道的單次憑證**：核准後 Mac 才開啟 Video 監聽（動態 port），並在 Control Channel 傳送 16-byte 隨機 `sessionToken`。Video 連線的第一個封包必須帶它；憑證錯誤、重複使用、逾時（5 秒）或過期（30 秒）都會被立刻斷線。
- 沒有任何已核准的裝置時，監聽與擷取都會停止。
- **v0.1 的限制：Control 與 Video 都是未加密的 TCP。** 同網路上能竊聽封包的人，可以看到 `clientId` 與憑證。請只在你信任的網路使用。TLS-PSK 排在 v0.2.0。

---

## 專案結構

```
WandDo/
├── Packages/WandDoCore/     跨平台 Swift Package（135 個單元測試）
│   ├── Theme/               WandDoTheme 雙主題、色票、WCAG 對比度、持久化
│   ├── Protocol/            Control 訊息（長度前綴 JSON）
│   ├── Geometry/            Quartz 座標、視窗配對、Minimap、Pencil 座標映射
│   ├── Gesture/             100ms 速度緩衝區、Flick/Cast 判定、重連退避
│   ├── Security/            連線授權狀態機、已信任裝置
│   ├── Network/             Control 的 NWProtocolFramer
│   └── Video/               AVCC 封包、Video Framer、傳輸伺服器、H.264 編碼器、抗塞車
├── Apps/WandDoMac/          macOS 選單列 App
└── Apps/WandDoPad/          iPadOS App
```

資料流：

```
Mac 顯示器 ─SCStream─▶ H264Encoder ─AVCC─▶ VideoTransportServer ══TCP══▶ iPad VideoClient ─▶ AVSampleBufferDisplayLayer
                                                                                              ▲ Pencil Hover/Squeeze
Mac WandDoEngine ◀── PeerAuthorizer ◀══ Control Channel（Bonjour _wanddo._tcp）══════════════ PencilEngine
```

Video 封包格式：`[type 1B][length 4B 大端][payload]`

| type | 內容 |
| --- | --- |
| `0x01` | Auth：16-byte sessionToken |
| `0x02` | Parameter Sets：SPS 與 PPS 原始位元組，每個 IDR 前都會送 |
| `0x03` | Frame：PTS（奈秒）、旗標（bit0＝關鍵幀）、AVCC（4 byte 長度前綴的 NALU） |

---

## 已知限制

- **尚未在實體 Apple Pencil Pro 上驗證。** Hover、Squeeze 與觸覺回饋的程式已寫好，但開發環境只有 iPad 模擬器（它不支援 Pencil）。Flick 與 Cast 的速度門檻只是估值，需要在實機上調整。**歡迎回報你的手感數值。**
- Pencil 懸浮感應高度只有約 12 mm。快甩抬筆會中斷 Hover，所以判定依賴緩衝區（已處理），但太慢的動作不會被判定。
- 只有「標準視窗」（`AXStandardWindow`）可以被控制。全螢幕視窗、某些 Electron／遊戲視窗、系統面板可能無法移動。
- 一次只串流一個顯示器，沒有音訊，不支援 HDR。同時連線多台 iPad 的情境沒有測試過。
- H.264 Level 5.2（2880×1620 @ 60）需要 iPad 硬體解碼支援；若有問題可降低解析度上限。
- 在實際 Wi-Fi 與 USB-C 網路上的延遲尚未量測。已設定 `TCP_NODELAY` 與 peer-to-peer，並在壅塞時丟幀補發 IDR，但沒有端對端延遲數據。
- 音量、Barrel Roll（筆身滾動）目前只預留，沒有使用。
- 沒有加密（見上方安全模型）。
- 光球、視窗高亮與 Cast 軌跡尚未在多螢幕與虛擬螢幕的各種排列（含負座標）上逐項驗收。

---

## 疑難排解

| 現象 | 處理 |
| --- | --- |
| iPad 找不到 Mac | 確認同一個網路；iPad 上 設定 > WandDo 開啟「本地網路」；Mac 的 WandDo 有在執行 |
| 視窗不會動 | Mac 的「輔助使用」尚未授權，或重建後簽章改變，需要重新勾選 |
| 沒有畫面 | 授權「螢幕錄製」後要重新啟動 WandDo；Mac 選單看串流狀態 |
| 畫面黑掉 | HUD → **要求畫面**；回到前景時 WandDo 也會自動要求 |
| 捏筆身沒反應 | iPad 設定 > Apple Pencil，「捏」不要設為忽略；確認使用的是 Pencil Pro |
| 被拒絕後想重試 | iPad 上按「再試一次」；或在 Mac 選單 → 已信任的 iPad 檢查 |

---

## 貢獻

歡迎 Issue 與 PR。送出前請確認：

```bash
cd Packages/WandDoCore && swift test
xcodebuild -project Apps/WandDoMac/WandDoMac.xcodeproj -scheme WandDoMac build
xcodebuild -project Apps/WandDoPad/WandDoPad.xcodeproj -scheme WandDoPad -destination 'generic/platform=iOS Simulator' build
```

專案以 **Swift 6 嚴格並行**建置，並要求零編譯警告。只使用 Apple 公開 API，不接受使用私有 SPI 的變更。

## 授權

[MIT License](LICENSE) © 2026 WandDo Contributors。

BetterDisplay 為第三方軟體，與本專案無關，請遵守它自己的授權條款。
