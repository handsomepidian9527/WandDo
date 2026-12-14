# WandDo 維護日誌

> 本文件按時間順序記錄專案的重大功能實作、視覺與架構決策、測試驗證與遺留卡點；新紀錄置頂，不改寫既有歷史紀錄。
> 記錄原則：「驗證結果」只寫實際執行過的結果；程式已寫但未實測的項目一律標明「未驗證」。

---

## [2026-12-14] 記錄實機使用回報之 4 項已知 Issue（已記錄，待後續修正）

- **變更與範圍**：
  - `MAINTENANCE_LOG.md`、`README.md`、`README.zh-TW.md`：補齊實機日常使用回報之已知 Issue 記錄，本輪未修改任何程式碼或專案設定。
- **新增已知 Issue（待後續排查與修正）**：
  1. **重開需要重開權限**：重開 App（或重新建置安裝）後，macOS 會要求重新授權權限。
  2. **強光環境下 iPad Air 鏡頭追蹤不穩**：環境光強烈時，iPad Air 前鏡頭不易穩定收入手部畫面；手部靜止不動、未操作或張開手掌時，可能出現漏檢（偵測不到）或多偵測到的情況。
  3. **旁人面向平板時手部偵測卡住**：有他人在旁並面向 iPad 鏡頭時，手部追蹤會卡住並停止偵測使用者的手。
  4. **雙手放大縮小不穩定**：雙手握拳／捏合進行視窗縮放（Two-Hand Resize）時表現不穩定。
- **驗證結果（實際執行過）**
  - 本輪僅更新文件記錄，未執行編譯或單元測試；程式碼狀態沿用前輪。

---

## [2026-12-13] 翻新中英文 README 版面、補齊公開/私有 API 與 Issue 揭露並推上遠端（已完成並推送）

- **變更與範圍**：
  - `README.md`、`README.zh-TW.md`：重構為精簡現代版面，加入平台/授權 Badges、預留 `<!-- DEMO_MEDIA_START --> ... <!-- DEMO_MEDIA_END -->` 實機展示影片／GIF 位置、更新內建虛擬延伸螢幕（`1194×834@2x`）、平行並排擺放建議、單掌橫拂暫停標示（Known Issue）、`372` 項核心測試數據、`KhaosT/CGVirtualDisplay`（Apache-2.0）與 `Stengo/DeskPad`（MIT）致謝，並將長篇隱私／私有 API 細節收斂至折疊區塊，消除原本「100% 公開 API」與私有 API 例外之間的敘述矛盾。
- **驗證結果（實際執行過）**
  - 文件內容已核對現行程式碼與 `MAINTENANCE_LOG.md` 實測紀錄；本輪未改動任何程式碼，沿用前輪 `372 tests` 與雙端建置通過狀態並直接完成 git commit 與推送至 `origin/main`。

---

## [2026-12-13] 暫停單掌橫拂功能並保留 Issue 追蹤＋跨螢幕放手跳過拋飛／貼邊（建置與安裝完成，穩定版收斂點）

- **變更與範圍**：
  - `Packages/WandDoCore/Sources/WandDoCore/Gestures/GestureEngine.swift`、`WandGesturePlugin.swift`、`PalmSwipeGesture.swift`：新增 `GestureEngineConfiguration.palmSwipeEnabled = false` 與 `GestureInput.palmSwipeEnabled`（預設停用單掌橫拂，保留既有程式碼與單元測試作為後續 Issue 追蹤）。
  - `Apps/WandDoMac/Sources/UI/ConsoleView.swift`：主控台標註「單掌橫拂（目前暫停）」並暫時停用動作選擇器，避免干擾基本跨螢幕操作。
  - `Apps/WandDoMac/Sources/Engine/WandDoEngine.swift`：`endGrab(releasedAt:)` 判定 `crossedDisplay == true`（已拖到不同螢幕）時，直接跳過 `localTracker.peek`（放手拋飛）與 `edgeTarget`（邊緣貼齊），直接穩穩放下，解決跨屏拖至 iPad 放手時被甩回主視窗的問題。
  - `Packages/WandDoCore/Tests/WandDoCoreTests/GoldenFourTests.swift`：新增 `disabledByDefaultToAvoidFalseTriggers` 測試，其餘拂掌測試透過 `swipeRunner()` 明確啟用 `palmSwipeEnabled = true` 維持驗證覆蓋。
- **已知 Issue 與後續方向**：
  - **Issue — 單掌橫拂（PalmSwipe）**：在真實鏡頭下與正常舉手移動／跨屏操作意圖過於接近、效果不彰，暫停預設啟用；後續待基本抓拖穩定、並接回／強化 **Apple Pencil** 整合後再評估是否重啟或改以其他手勢觸發。
- **驗證結果（實際執行過）**
  - `WandDoCore`（`swift test`）：**372 tests in 57 suites 全數通過**（4.339s，0 failures）。
  - `WandDoMac`（Debug）：`xcodebuild` **BUILD SUCCEEDED**（0 編譯錯誤，1 則系統 `appintentsmetadataprocessor` 警告），已覆蓋更新 `/Applications/WandDo.app`。
  - `WandDoPad`（Debug-iphoneos，目標 `00008122-001221600A23801C`）：`xcodebuild` **BUILD SUCCEEDED**（0 編譯錯誤，1 則系統 `appintentsmetadataprocessor` 警告）。
  - 實機安裝：`xcrun devicectl device install app` 成功安裝 `com.linchengen.wanddo.pad` 至實體 iPad（`吃藥一定ipad溫開水` / iPad Air 11-inch M3）。
- **尚未驗證**：跨螢幕放手完全跳過拋飛／貼邊後之實機穩定度；Apple Pencil 整合方向待後續規劃。

---

## [2026-12-13] 跨螢幕拖曳放手防彈回＋拂掌完成光球提示＋雙端安裝（建置與安裝完成，待實機驗收）

- **變更與範圍**：
  - `Apps/WandDoMac/Sources/Engine/WandDoEngine.swift`：
    - `castTargets(for:)`: 當視窗已從 `dragStartDisplay` 跨到另一個螢幕時，排除原螢幕作為快甩目標，避免放手瞬間手回縮被誤判為拋回主螢幕。
    - `fixSizeAfterDrop(window:startDisplay:)`: 改以使用者實際放手當下的 `window.frame` 判定目標螢幕並透過 `WindowMovePlan` 執行 `Size → Position → Size` 校正，避免較大視窗跨到 `1194×834` 虛擬螢幕放手時超框被系統彈回主螢幕。
  - `Apps/WandDoMac/Sources/Hands/HandCoordinator.swift`：`performPalmSwipe` 成功時同步呼叫 `engine.overlay.showChip` 顯示「←／→ 切換桌面」或「←／→ 送往左／右側螢幕」即時畫面提示。
- **驗證結果（實際執行過）**
  - `WandDoCore`（`swift test`）：**371 tests in 57 suites 全數通過**（3.491s，0 failures）。
  - `WandDoMac`（Debug）：`xcodebuild` **BUILD SUCCEEDED**（0 編譯錯誤，1 則系統 `appintentsmetadataprocessor` 警告），已覆蓋更新 `/Applications/WandDo.app`。
  - `WandDoPad`（Debug-iphoneos，目標 `00008122-001221600A23801C`）：`xcodebuild` **BUILD SUCCEEDED**（0 編譯錯誤）。
  - 實機安裝：`xcrun devicectl device install app` 成功安裝 `com.linchengen.wanddo.pad` 至實體 iPad（`吃藥一定ipad溫開水` / iPad Air 11-inch M3）。
- **尚未驗證**：跨螢幕拖曳至 iPad 放手是否完全不再彈回主螢幕、拂掌光球提示與操作手感實機驗收。

---

## [2026-12-13] 雙鏡頭權重融合（Phase B）＋單掌橫拂重設計（Phase A）＋雙端安裝（建置與安裝完成，待實機驗收）

- **Phase B 變更與範圍（雙鏡頭權重模型）**：
  - `Packages/WandDoCore/Sources/WandDoCore/Hands/DualCameraFusion.swift`：`update` 新增 `orbSource` 與 `deferSwitch` 參數，建立統一計分權重（基礎信心＋主手離畫面中心居中度最高 `0.25`＋光點／視窗所在螢幕加權，拖曳中 `0.40`／瞄準 `0.15`＋非拖曳面向加權 `0.70`），並支援在進行明確橫拂（`deferSwitch == true`）時暫緩一般切換（失手時仍即時接管）。
  - `Apps/WandDoMac/Sources/Hands/HandCoordinator.swift`：依抓取視窗中心或最新光球座標計算 `orbSource` 並傳入 `fusion.update`。
  - `Packages/WandDoCore/Tests/WandDoCoreTests/DualCameraFusionTests.swift`：新增 `orbLocalityAnchorsCameraDuringDragAndHandsOverWhenOrbCrosses` 與 `deferSwitchPausesNormalSwitchDuringSwipeButAllowsLossTakeover`。
- **Phase A 變更與範圍（單掌橫拂 4 狀態重設計）**：
  - `Packages/WandDoCore/Sources/WandDoCore/Gestures/WandGesturePlugin.swift`：`SwipeDetector` 新增可選 `useSubWindow` 短區間掃描（含方向一致性檢查，排除起手前停頓稀釋且不影響 `ModalPickGesture`）與 `hasActiveMotion(now:)`。
  - `Packages/WandDoCore/Sources/WandDoCore/Gestures/PalmSwipeGesture.swift`：改為穩定張掌（`.openPalm`）起手、揮動過程容許 `.other` 與最多 `0.08s` 掉幀容錯、暴露 `isArmed` / `isSwiping`（上限 `0.20s`）與「張掌就緒・快速左右拂」提示。
  - `Packages/WandDoCore/Sources/WandDoCore/Gestures/GestureEngine.swift`：暴露 `isPalmArmed` 與 `isSwiping`。
  - `Apps/WandDoMac/Sources/System/SystemActions.swift` 與 `Apps/WandDoMac/Sources/Hands/HandCoordinator.swift`：確認張掌就緒時鎖定 `swipeTargetID` 避免掃送錯視窗；`switchSpace` 回傳實際執行布林值以反映輔助使用權限狀態。
  - `Packages/WandDoCore/Tests/WandDoCoreTests/GoldenFourTests.swift`：將 `curledFingersCanSwipeAtModerateSpeed` 替換為張掌起手防誤觸、動態模糊轉 `.other`、起手前停頓短區間成功與 `0.06s` 掉幀恢復四項測試。
- **驗證結果（實際執行過）**
  - `WandDoCore`（`swift test`）：**371 tests in 57 suites 全數通過**（4.099s，0 failures）。
  - `WandDoMac`（Debug）：`xcodebuild` **BUILD SUCCEEDED**（0 編譯錯誤，1 則系統 `appintentsmetadataprocessor` 警告），已覆蓋更新 `/Applications/WandDo.app`。
  - `WandDoPad`（Debug-iphoneos，目標 `00008122-001221600A23801C`）：`xcodebuild` **BUILD SUCCEEDED**（0 編譯錯誤，1 則系統 `appintentsmetadataprocessor` 警告）。
  - 實機安裝：`xcrun devicectl device install app` 成功安裝 `com.linchengen.wanddo.pad` 至實體 iPad（`吃藥一定ipad溫開水` / iPad Air 11-inch M3）。
- **尚未驗證**：雙鏡頭權重融合於雙螢幕中間拖曳的實機準確度、張掌起手＋短區間橫拂實機成功率與誤觸改善幅度。

---

## [2026-12-13] 強化揉眼睛防誤觸與 iPad 回程拖曳接力＋雙端安裝（建置與安裝完成，待實機驗收）

- **變更與範圍**：
  - `Packages/WandDoCore/Sources/WandDoCore/Hands/FaceOverlapIgnore.swift`：新增 `topExpansion = 0.15`、將 `sideExpansion` 由 `0.10` 調為 `0.15`，並在 `ignores(_:faces:)` 同步檢查 `pointTip` 與 `pinchPoint`（原本僅檢查手掌與手腕），涵蓋揉眼睛或推眼鏡動作。
  - `Apps/WandDoMac/Sources/Camera/CameraWandTracker.swift`：加入 `lastFaceBoxesTime` 快取最後一次有效臉框 1.5 秒，避免手遮住臉導致臉框瞬間消失而破防。
  - `Packages/WandDoCore/Sources/WandDoCore/Hands/DualCameraFusion.swift`：在 `atEdge` 中，拖曳期間（`dragging == true`）將邊緣門檻與停留時間放寬為 `0.90` / `0.06s`，且在同螢幕停留滿 `0.60s` 後自動重新解鎖反向接力（非拖曳狀態仍維持嚴格防抖）。
  - `Packages/WandDoCore/Tests/WandDoCoreTests/FaceOverlapIgnoreTests.swift`：新增 `fingertipsTouchingEyeOrForeheadAreaAreIgnored` 測試。
- **驗證結果（實際執行過）**
  - `WandDoCore`（`swift test`）：**366 tests in 57 suites 全數通過**（3.557s，0 failures）。
  - `WandDoMac`（Debug）：`xcodebuild` **BUILD SUCCEEDED**（0 編譯錯誤，1 則系統 `appintentsmetadataprocessor` 警告），已覆蓋更新 `/Applications/WandDo.app`。
  - `WandDoPad`（Debug-iphoneos，目標 `00008122-001221600A23801C`）：`xcodebuild` **BUILD SUCCEEDED**（0 編譯錯誤，1 則系統 `appintentsmetadataprocessor` 警告）。
  - 實機安裝：`xcrun devicectl device install app` 成功安裝 `com.linchengen.wanddo.pad` 至實體 iPad（`吃藥一定ipad溫開水` / iPad Air 11-inch M3）。
- **尚未驗證**：揉眼睛／臉部遮擋防誤觸實機手感、iPad 拖回 Mac 接力流暢度（前一版影片已驗證 Mac → iPad 拖曳成立，但回程微卡與揉眼誤觸待本版實測）。

---

## [2026-12-13] 修復跨鏡頭交接抓錯手（左右手狀態同步）＋雙端簽名建置安裝（建置與安裝完成，待實機驗收）

- **變更與範圍**：
  - `Packages/WandDoCore/Sources/WandDoCore/Hands/HandSelector.swift`：新增 `preferredChirality: Chirality?`。當待機鏡頭（`rolesLocked == false`）收到跨鏡頭交接的優先左右手時，不再沿用相反手的舊 `stickyID`，優先鎖定同側手且不以相反手接手（支援 `.autoSingle` 與 `.twoHand`）。
  - `Apps/WandDoMac/Sources/Hands/HandCoordinator.swift`：`rolesLocked` 改為僅鎖定目前主控鏡頭；抓取期間記錄主手左右手身分 `grabChirality`，並同步設為待機鏡頭的 `preferredChirality`，解決從 iPad 拖回 Mac 時抓到錯誤手的問題。
  - `Packages/WandDoCore/Tests/WandDoCoreTests/TwoHandTrackingTests.swift`：新增 `preferredChiralityPreventsWrongHandHandoff` 單元測試。
- **驗證結果（實際執行過）**
  - `WandDoCore`（`swift test`）：**365 tests in 57 suites 全數通過**（3.754s，0 failures）。
  - `WandDoMac`（Debug）：`xcodebuild` **BUILD SUCCEEDED**（0 編譯錯誤，1 則系統 `appintentsmetadataprocessor` 警告），已覆蓋更新 `/Applications/WandDo.app`。
  - `WandDoPad`（Debug-iphoneos，目標 `00008122-001221600A23801C`）：`xcodebuild` **BUILD SUCCEEDED**（0 編譯錯誤，1 則系統 `appintentsmetadataprocessor` 警告）。
  - 實機安裝：`xcrun devicectl device install app` 成功安裝 `com.linchengen.wanddo.pad` 至實體 iPad（`吃藥一定ipad溫開水` / iPad Air 11-inch M3）。
- **尚未驗證**：真實雙鏡頭往返跨屏接力（含同側手交接不抓錯手）、46% 桌面防誤觸實機手感。

---

## [2026-12-13] 左右邊緣換鏡頭與桌面防誤觸（建置完成，未安裝）

- **調整**：沿用既有未提交變更。左右相鄰且兩端各有一隻信心達標的主手時，往鄰屏方向進入映射區最後 6% 約 0.10 秒即可接手，切換間隔至少 0.20 秒。若新鏡頭的手仍靠回程邊緣，移回內側超過 20% 才重新允許反向接力。保留雙手完整度優先。
- **拖曳**：保留各自瞄準範圍，抓取允許水平越界，沿用 sourceEpoch、grabReanchor 與 reanchorDrag。兩端的手部位置在 Quartz 全域光球位置對齊；瞄準時 0.20 秒內消除偏移，抓取時保留偏移。
- **忽略區**：下方預設由 25% 改為 46%，涵蓋回報的畫面高度 55%～75%，已追蹤手掌保留 4% 緩衝。AppModel 繼續優先讀取已存設定，25% 時主控台提供只更新下方的按鈕。未直接改寫裝置偏好。
- **已驗證**：WandDoCore 執行 swift test，364 項測試、57 組全部通過。新增左右排列、往返防抖、低信心、跨界與座標對齊、桌面手位及追蹤緩衝測試。WandDoMac（Debug macOS）與 WandDoPad（Debug generic iOS 真機目標）皆未簽名建置成功，0 編譯錯誤，各有 1 則 appintentsmetadataprocessor 系統警告。
- **未驗證**：真實鏡頭的邊界手感、同一視窗往返是否全程不中斷且不跳動、桌面誤觸改善幅度、舊設定提示操作。未覆蓋 /Applications/WandDo.app 或實體 iPad。

---

## [2026-12-13] Step 3 雙平台簽名建置與實機安裝（建置與安裝完成，待實機操作驗收）

- **變更與範圍**：未改動程式碼，將 Kiro 完成的 Step 1 + Step 2 修改建置並部署至實機。
- **驗證結果（實際執行過）**
  - `WandDoMac`（Debug）：`xcodebuild` **BUILD SUCCEEDED**（0 編譯錯誤，1 則系統 `appintentsmetadataprocessor` 警告），已覆蓋更新 `/Applications/WandDo.app`。
  - `WandDoPad`（Debug-iphoneos，目標 `00008122-001221600A23801C`）：`xcodebuild` **BUILD SUCCEEDED**（0 編譯錯誤，1 則系統 `appintentsmetadataprocessor` 警告）。
  - 實機安裝：`xcrun devicectl device install app` 成功安裝 `com.linchengen.wanddo.pad` 至實體 iPad（`吃藥一定ipad溫開水` / iPad Air 11-inch M3）。
- **尚未驗證**
  - 實機啟動「建立 iPad 專用延伸虛擬螢幕」開關與關閉開關（確認關閉時是否立即移除虛擬螢幕）。
  - iPad 連線後的延伸桌面 60 FPS 畫質與延遲、跨螢幕拖曳接力與雙手縮放實機手感。

---

## [2026-12-13] 瘦身＋修回雙手縮放＋跨屏鏡頭接力；內建 iPad 虛擬延伸螢幕（單元測試與雙平台建置通過，未做實機操作驗證）
- **Step 1 變更與範圍**
  - `HandCoordinator.clamp` 恢復為直接夾在全部顯示器聯集（`QuartzGeometry.clamp(point, to: displays)`），不再鎖死單一螢幕。移除上一輪未提交修改裡只為畫面標記而設的 `pairMarkers/pairTime`；保留來源切換與 `sourceEpoch` 重新對齊（抓取走既有的 `.grabReanchor` → `reanchorDrag`，未另寫跨屏狀態機）。`GrabThrowGesture` 的 `handLostGrace = 1.5s` 未改。
  - `DualCameraFusion`：移除「面向鏡頭看不到手就整體回傳 `.none`」的硬擋。新規則：看到較多手的鏡頭優先（雙手模式）；只有一端看得到手就由它立刻接手；兩端條件相當才用面向決勝，再不然比手部信心。
  - `TwoHandExpandGesture`：`handGrace` 調回 0.6 秒；起手前新增 `startGrace`（0.2 秒），單幀距離略小於門檻或姿勢閃動不再清掉已累積的抓握時間；縮放中手回來而穩定姿勢尚未重建時，改看原始姿勢續行（`GestureHand.isGrabbingNow`），避免寬限被姿勢防抖吃掉。
  - `WandDoEngine.beginExpand(near:displayID:)`：指定螢幕上找不到視窗時，退回在全部視窗中尋找。
- **Step 2 變更與範圍**
  - 新增 `Apps/WandDoMac/Sources/Display/VirtualDisplayService.swift`（單一檔案、`VirtualDisplayProviding` protocol 後方）：以 Objective-C 執行階段（`NSClassFromString`＋KVC＋方法實作指標，無橋接標頭）建立 `CGVirtualDisplay` 延伸虛擬螢幕，預設 1194×834 @2x（2388×1668 像素）、60Hz。每個類別與方法先檢查存在，缺少時丟出 `VirtualDisplayError`（主控台顯示原因），不崩潰。放掉參照即移除；`AppModel.stop()` 也會移除。**這是專案裡唯一的私有介面**，README、GUIDE 已更正原本「零私有 API」的說法。
  - 主控台「串流目標顯示器」區新增開關「建立 iPad 專用延伸虛擬螢幕」（預設關閉）；開啟後 `effectiveStreamDisplayID` 優先指向它，此時手動的串流目標選單停用。
  - 新增 `THIRD_PARTY_NOTICES.md`（KhaosT/CGVirtualDisplay Apache-2.0、Stengo/DeskPad MIT；未複製任何原始碼，未使用 GPL 程式碼）。
- **驗證結果（實際執行過）**
  - `WandDoCore`（`swift test`）：**361 tests in 57 suites 全數通過**。新增／更新：雙鏡頭跨屏接力不中斷、雙手優先於面向、面向只在手數相同時決勝、雙手縮放起手對單幀波動的容忍、遮擋 0.5 秒內恢復不跳尺寸且超過寬限結束；兩個舊測試（面向硬擋、0.33 秒寬限）依新規則改寫。
  - `WandDoMac`（Debug）與 `WandDoPad`（Debug，iOS Simulator，不簽章）：**BUILD SUCCEEDED**，0 編譯警告（僅系統 `appintentsmetadataprocessor` 一則）。
  - 虛擬螢幕實測（獨立短命程序、約 3 秒，用本檔案原始碼）：在 macOS 26 上建立成功，顯示器點尺寸 1194×834、模式像素 2388×1668 @60Hz、非鏡像、非主螢幕、`NSScreen` 看得到；移除後 `CGGetOnlineDisplayList` 不再包含它。
- **尚未驗證**
  - 沒有用真實鏡頭與真手走過跨屏拖曳、雙手縮放；沒有在 WandDo 主控台實際打開開關、也沒有讓 iPad 連線串流虛擬螢幕（含 `SCStream` 擷取它、Pencil 與延伸桌面實際體驗）。
  - 虛擬螢幕只在 macOS 26 驗證；其他 macOS 版本與日後更新是否仍可用，未知。
  - 未覆蓋安裝 `/Applications/WandDo.app`，也未安裝到實體 iPad（依指示等確認後再做）。
- **下一步**：確認後做實機建置與安裝；實機先測：開關建立虛擬螢幕後 iPad 是否看到獨立桌面、抓著視窗拖過 Mac↔虛擬螢幕邊界、雙手縮放起手與短暫遮擋。
---

## [2026-12-12] v0.5.0 雙平台建置與 iPad 實機安裝（建置與安裝完成，待實機操作驗收）

- **變更與範圍**：未改動程式碼，針對目前 `main`（`c0d9ed3`，v0.5.0）執行 `WandDoCore` 單元測試、macOS 與 iPadOS Debug 建置，並將 `WandDoPad` 安裝至已連線之實體 iPad（`吃藥一定ipad溫開水` / iPad Air 11-inch M3）。
- **驗證結果**：
  - `WandDoCore`（`swift test`）：**345 tests in 56 suites 全數通過**（3.550s，0 failures）。
  - `WandDoPad`（`xcodebuild` Debug-iphoneos，目標 `00008122-001221600A23801C`）：**BUILD SUCCEEDED**（0 編譯錯誤，1 則系統 `appintentsmetadataprocessor` 警告）。
  - `WandDoMac`（`xcodebuild` Debug macOS）：**BUILD SUCCEEDED**（0 編譯錯誤，1 則系統 `appintentsmetadataprocessor` 警告）。
  - 實機安裝：`xcrun devicectl device install app` 成功安裝 `com.linchengen.wanddo.pad` 至實體 iPad。
- **已知限制與下一步**：
  - 本輪尚未在實體 iPad／Mac 上實際啟動配對、量測串流延遲、驗證前鏡頭橫直放方向或走查黃金 4 式與 Pencil Pro 手感；待人工實機測試後再依實測痛點進行優化。

---

## [2026-12-11] 補建維護日誌並回溯 v0.4.0（v1.0-rc）現況（僅依文件回溯，本輪未重跑測試與實機驗證）

- **變更與範圍**：依既有 `README.md` 與 `docs/GUIDE.zh-TW.md` 回溯整理目前交付現況並建立本維護日誌；原文件未逐版標註日期，故先以現況基準彙整，後續改動依實際日期置頂追加。本輪未改動任何程式碼。
  - **架構與模組**：採 Swift 6 嚴格並行與 100% Apple 公開 API，包含 `Packages/WandDoCore`（純邏輯手勢引擎、鏡頭融合、幾何與假時間單元測試）、`Apps/WandDoMac`（`Vision` 手部追蹤、`AXUIElement` 視窗引擎、Magic Orb 覆蓋層、`SCStream` + `VideoToolbox` H.264 串流、主控台）與 `Apps/WandDoPad`（iPadOS 17.5+ `AVSampleBufferDisplayLayer`、Apple Pencil Pro Squeeze／懸浮／觸控、前鏡頭輔助與 HUD）。
  - **v0.4.0（v1.0-rc）核心能力與歷史演進**：將「黃金 4 式」（自然舉手瞄準、握拳／捏合按住抓拖與甩動排版含 1.5s 遮擋寬限、雙手拉合縮放與雙手外撥 Mission Control、單掌橫拂切桌面／送鄰屏）重構為 `WandGesturePlugin`；移除舊版劍指瞄準與停留面板衝突路徑；加入本地 `Vision` 臉部防誤觸守衛（選配「僅限本人」比對儲存於 macOS Keychain 的 `VNFeaturePrintObservation`）、Safari 分頁 AppleScript 操作、Arcane Dark／Starlight Fantasy 雙主題。歷史演進為 `v0.1.0`（60fps 串流、光球、TOFU 配對、AX 控制）→ `v0.2.0`（Mac 鏡頭追蹤、空中 Squeeze 鎖定）→ `v0.3.0`（混合鎖定、慣用手過濾、鍵盤忽略區、雙鏡頭融合）→ `v0.4.0`（黃金 4 式外掛化與臉部守衛）。
- **驗證結果**：**本輪未驗證**（本輪僅依既有文件回溯建檔，未重新執行 `cd Packages/WandDoCore && swift test`、`xcodebuild` 雙平台建置，亦未於實體 Mac／iPad 重測）。
- **證據與缺口**（依 `docs/GUIDE.zh-TW.md` 實況誠實標註）：
  - iPad 前鏡頭透過 `AVCaptureDevice.RotationCoordinator` 轉正方向，但**不同擺放（橫放、直放、支架）之方向正確性尚未在實機驗證**。
  - 區域網路已啟用點對點網路參數與 `TCP_NODELAY`，但 **Wi-Fi、USB 網路與點對點連線的實際延遲尚未量測**；多台 iPad 同時連線未測試。
  - 連線目前無加密（TLS-PSK 列於 `v0.5.0`）、Apple Pencil Barrel Roll 僅預留未使用、Safari 分頁僅支援目前選取分頁之網址轉移。
- **下一步**：先執行 `swift test` 與雙平台 `xcodebuild` 補齊可核對測試數據，並按 `docs/GUIDE.zh-TW.md` 實機驗證 iPad 雙鏡頭各種擺放方向與連線延遲；再推進 `v0.5.0`（Barrel Roll、TLS-PSK 加密配對與 Homebrew Cask）。
