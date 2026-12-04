# WandDo 詳細指南（v0.2.0）

這份指南補充 [README](../README.zh-TW.md) 沒有細說的部分：操作方式、權限、配對與安全模型、BetterDisplay 虛擬螢幕設定，以及已知限制。

## 操作方式

### 兩種瞄準方式

| | 鏡頭魔杖（Mac） | 觸碰玻璃（iPad） |
| --- | --- | --- |
| 怎麼做 | 在 Mac 前面，握著 Apple Pencil 的手在空中移動 | 手指或筆尖在 iPad 畫面上拖曳 |
| 開關 | Mac 主控台或選單的「鏡頭魔杖追蹤」 | 一直可用 |
| 懸浮瞄準 | — | iPad HUD 的「懸浮瞄準（約 1 公分）」，**預設關閉** |

鏡頭追蹤的是**手**（食指與拇指指尖的中點，也就是握筆的位置），不是筆本身，所以筆尖或筆尾朝向電腦都可以。影像只在這台 Mac 的記憶體裡逐幀處理，不錄影、不儲存、不上傳；關閉開關後鏡頭綠燈立即熄滅。

### 鎖定、拖曳、排版、拋飛

1. 用光球瞄準一個視窗（視窗會亮起外框）。
2. **捏一下** Apple Pencil Pro 筆身 → 鎖定該視窗（筆身有觸覺回饋）。筆不需要在 iPad 上方，在空中也行；沒有螢幕座標時，Mac 會鎖定光球目前瞄準的視窗。
3. 鎖定後：
   - **平緩移動**：視窗跟著光球走，可以拖到任何位置，包含另一個螢幕。
   - **快速揮動**：往左／右／上／下依序是左半屏、右半屏、最大化、最小化；朝相鄰螢幕的方向更快地揮，視窗會**拋到那個螢幕**。完成後自動解鎖。
4. 想直接放開：再捏一下。

iPad HUD 與 Mac 主控台都會顯示「已鎖定 App 名稱」。如果缺少輔助使用權限，會直接顯示提示而不是默默失敗。

HUD 的抓取模式可切換為「按住抓取」：捏住期間鎖定，放開時依最後 100 ms 的動作判定排版。

### 揮動門檻

揮動門檻是「速度（點／秒）」，**預設值只是起點**，請依你的手感調整：

- 在 iPad 上（觸碰、懸浮）：iPad HUD 的 Flick／Cast 滑桿。
- 用鏡頭魔杖：Mac 主控台的「快揮門檻」與「跨屏拋飛門檻」。

如果拖曳視窗時常被誤判成排版，把門檻調高；如果揮不動，調低。鎖定後有約 0.25 秒的緩衝期，避免捏筆當下的手抖被誤判。

### Debug 預覽模式

主控台或選單的 **Debug 預覽**（也可以用 `--debug-preview` 參數啟動）。不需要 iPad：滑鼠代替光球，面板按鈕代替 Squeeze 與快揮。抓取後移動滑鼠會拖曳視窗。Cast 需要兩個以上的螢幕。

## 權限

| 權限 | 在哪 | 用途 |
| --- | --- | --- |
| 輔助使用（Accessibility） | Mac | 鎖定、移動、縮放、最小化其他 App 的視窗 |
| 螢幕錄製（Screen Recording） | Mac | 擷取顯示器串流給 iPad。授權後要**重新啟動** WandDo 才會生效 |
| 相機（Camera） | Mac | 鏡頭魔杖追蹤。只在你開啟開關時才會要求與使用 |
| 本地網路 | Mac、iPad | Bonjour 探索與區網連線 |

- Mac 端**關閉了 App Sandbox**，因為控制其他 App 的視窗無法在沙盒內運作。
- 串流期間 macOS 會顯示螢幕錄製的系統指示；沒有任何 iPad 連線影像時，WandDo 不會擷取螢幕。
- 較新的 macOS 版本會定期詢問你是否繼續允許螢幕錄製，這是系統行為。
- 用不同簽章重新建置後，系統會把它當成另一個 App，授權要重新勾選。固定使用你自己的 Team 可以避免。

## 配對與安全模型（v0.2）

- **首次連線核准（Trust-on-First-Use）**：iPad 產生並保存一個 `clientId`。未核准前，Mac 會丟棄並斷線任何 `hover`／`grab`／`action`（含 Cast）／`requestKeyframe`。核准對話框的預設鍵是 Esc＝拒絕；「允許並記住」沒有綁定 Return，避免你正在打字時誤觸。
- 要撤銷：Mac 主控台的「已信任的 iPad」→ 忘記。
- **影像通道的單次憑證**：核准後 Mac 才開啟 Video 監聽（動態 port），並在 Control Channel 傳送 16 byte 隨機 `sessionToken`。Video 連線的第一個封包必須帶它；憑證錯誤、重複使用、逾時（5 秒）或過期（30 秒）都會被立刻斷線。
- 沒有任何已核准的裝置時，監聽與擷取都會停止。
- **限制：Control 與 Video 目前是未加密的 TCP。** 同網路上能竊聽封包的人可以看到 `clientId` 與憑證，請只在你信任的網路使用。TLS-PSK 排在 v0.3.0。

## 用 BetterDisplay 建立免費虛擬螢幕

WandDo 串流的是 Mac 的一個**顯示器**。沒有第二個實體螢幕時，可以用 [BetterDisplay](https://github.com/waydabber/BetterDisplay) 建立虛擬螢幕。它是獨立的第三方 App，WandDo 不內含也不依賴它。

> 免費與付費的功能範圍以 BetterDisplay 官方說明為準。截至撰寫時，虛擬螢幕的基本功能對非商業用途免費，進階虛擬螢幕功能需要 Pro。介面文字可能隨版本改變，下面只描述步驟的意圖，具體選單請查官方 Guide。

1. **安裝**：從 BetterDisplay 的 GitHub 頁面下載對應你 macOS 版本的版本，或 `brew install --cask betterdisplay`。
2. **建立虛擬螢幕**：開啟 BetterDisplay，在選單列圖示的選單裡新增一個 Virtual Screen（虛擬螢幕）。
3. **選擇解析度與比例**：讓虛擬螢幕的**長寬比與你的 iPad 一致**，畫面才會填滿而沒有黑邊。
   - 11 吋機種約 1.44:1（例如 iPad Pro 2420×1668、iPad Air 2360×1640）。
   - 13 吋機種約 4:3（例如 iPad Pro 2752×2064、iPad Air 2732×2048）。
   - 你的機種的實際像素以 Apple 的規格頁為準；挑一個同比例的解析度即可。WandDo 會把串流的長邊限制在 2880 像素。
4. 到 **系統設定 > 顯示器** 確認新螢幕出現，並拖動它的排列位置。
5. 在 WandDo 主控台的「串流目標顯示器」選它（有副螢幕或虛擬螢幕時，預設會自動選副螢幕）。
6. iPad 連線後，把視窗拖到那個螢幕就能在 iPad 上看到。

**排列位置決定 Cast 的方向**：虛擬螢幕放在主螢幕右邊，就是往右快揮；放在上方，就是往上快揮。

## 已知限制

- **v0.2 的鏡頭魔杖、空中捏合鎖定與拖曳是新功能。** 手勢門檻、平滑度與追蹤範圍都是初始值，需要在你的環境（光線、背景、座位距離）調整。歡迎回報你的數值與手感。
- 鏡頭追蹤的是手，不是筆。光線很暗、手被遮住、背景有其他手或類似物件都會影響穩定度；目前只追蹤一隻手。
- 用觸碰或懸浮瞄準時，快揮由 iPad 判定；用鏡頭魔杖時由 Mac 判定。兩者的速度單位不同（iPad 視圖點／秒與 Mac 螢幕點／秒），門檻分開設定。
- 拖曳以最多約 50 Hz 透過 Accessibility 更新視窗位置。某些 App 回應較慢，視窗可能比光球慢半拍。
- 只有「標準視窗」（`AXStandardWindow`）可以被控制。全螢幕視窗、某些 Electron／遊戲視窗與系統面板可能無法移動。
- 拖到解析度不同的螢幕後，WandDo 會依「縮小 → 移動 → 再設一次尺寸」的順序修正，避免被系統鉗制。
- 一次只串流一個顯示器，沒有音訊，不支援 HDR。同時連線多台 iPad 的情境沒有測試過。
- USB-C 網路與 AWDL 點對點連線已啟用 `peer-to-peer` 與 `TCP_NODELAY`，但實際延遲尚未量測。
- 筆尖朝向電腦或筆尾朝向電腦都能追蹤，但 Barrel Roll（筆身滾動）目前只預留，沒有使用。
- 沒有加密（見上方安全模型）。

## 疑難排解

| 現象 | 處理 |
| --- | --- |
| iPad 找不到 Mac | 確認同一個網路；iPad 設定 > WandDo 開啟「本地網路」；Mac 的 WandDo 有在執行 |
| 視窗鎖不住、不會動 | 主控台的「輔助使用」燈號；重建後簽章改變要重新勾選 |
| 沒有畫面 | 授權「螢幕錄製」後要重新啟動 WandDo；看主控台的串流狀態 |
| 鏡頭魔杖沒反應 | 主控台的「相機」燈號與追蹤狀態；把握筆的手舉到鏡頭前；調高「手的移動範圍」 |
| 捏筆身沒反應 | iPad 設定 > Apple Pencil，「捏」不要設為忽略 |
| 捏了有震動但沒鎖定 | 看 HUD 或主控台的提示：通常是還沒有光球位置，或缺少輔助使用權限 |
| 畫面黑掉 | HUD →「要求畫面」；回到前景時 WandDo 也會自動要求 |
| 被拒絕後想重試 | iPad 上按「再試一次」；或在 Mac 主控台檢查已信任的 iPad |

## 開發

```bash
cd Packages/WandDoCore && swift test
xcodebuild -project Apps/WandDoMac/WandDoMac.xcodeproj -scheme WandDoMac build
xcodebuild -project Apps/WandDoPad/WandDoPad.xcodeproj -scheme WandDoPad -destination 'generic/platform=iOS Simulator' build
```

專案以 Swift 6 嚴格並行建置並要求零編譯警告。只使用 Apple 公開 API，不接受使用私有 SPI 的變更。

## 資料流

```text
Mac 顯示器 ─SCStream─▶ H264Encoder ─AVCC─▶ VideoTransportServer ══TCP══▶ iPad VideoClient ─▶ AVSampleBufferDisplayLayer

Mac 前置鏡頭 ─Vision─▶ CameraWandTracker ─┐
iPad 觸控／懸浮／Squeeze ══ Control Channel ══▶ ControlServer ─▶ WandDoEngine ─▶ 光球覆蓋層 + AX 視窗移動
                       ◀══ lockState（已鎖定 App／失敗原因／完成動作）══
```
