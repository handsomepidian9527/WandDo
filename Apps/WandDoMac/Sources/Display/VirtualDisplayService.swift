import CoreGraphics
import Foundation
import ObjectiveC

// 內建的 iPad 專用延伸虛擬螢幕。
//
// ⚠️ 這是整個專案裡**唯一**用到私有類別的地方：CGVirtualDisplay 沒有公開的 SDK 標頭。
// 這裡不引入標頭或橋接檔，改用 Objective-C 執行階段（NSClassFromString＋KVC＋方法實作指標）呼叫，
// 全部集中在這一個檔案，而且每一步都先確認類別與方法存在：未來 macOS 拿掉或改名時，
// `create` 會丟出 `VirtualDisplayError`（主控台顯示原因），不會崩潰，也不影響其他功能。
//
// 介面（類別與方法名稱）參考 KhaosT/CGVirtualDisplay（Apache-2.0）與 Stengo/DeskPad（MIT）；
// 程式碼是自己寫的，沒有複製任何專案的原始碼。授權與致謝見 THIRD_PARTY_NOTICES.md。

struct VirtualDisplaySpec: Equatable {
    var name = "WandDo iPad"
    /// 邏輯解析度（點）。預設是 iPad Pro 11" 的 1194×834@2x，也就是 2388×1668 像素，供 SCStream 直接擷取。
    var width = 1194
    var height = 834
    var refreshRate = 60.0
    /// 2x HiDPI：像素是邏輯解析度的兩倍。
    var hiDPI = true
    /// 約 264 ppi 的實體尺寸（毫米），讓系統算出合理的縮放。
    var sizeInMillimeters: CGSize {
        let scale = hiDPI ? 2.0 : 1.0
        return CGSize(width: Double(width) * scale / 264 * 25.4, height: Double(height) * scale / 264 * 25.4)
    }
}

struct VirtualDisplayError: Error, LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

@MainActor
protocol VirtualDisplayProviding: AnyObject {
    /// 目前存在的虛擬螢幕。沒有時是 nil。
    var displayID: CGDirectDisplayID? { get }
    /// 建立（已存在就先移除再建）。失敗時丟出可讀的錯誤。
    func create(_ spec: VirtualDisplaySpec) throws -> CGDirectDisplayID
    /// 移除虛擬螢幕。沒有時什麼都不做。
    func destroy()
}

@MainActor
final class VirtualDisplayService: VirtualDisplayProviding {
    private var display: NSObject?

    var displayID: CGDirectDisplayID? {
        (display?.value(forKey: "displayID") as? NSNumber)?.uint32Value
    }

    func create(_ spec: VirtualDisplaySpec) throws -> CGDirectDisplayID {
        destroy()
        guard let descriptorClass = NSClassFromString("CGVirtualDisplayDescriptor") as? NSObject.Type,
              let settingsClass = NSClassFromString("CGVirtualDisplaySettings") as? NSObject.Type,
              let modeClass = NSClassFromString("CGVirtualDisplayMode"),
              let displayClass = NSClassFromString("CGVirtualDisplay")
        else { throw VirtualDisplayError(message: "這個 macOS 版本沒有提供虛擬螢幕（系統內部類別不存在）。") }

        let scale = spec.hiDPI ? 2 : 1
        let descriptor = descriptorClass.init()
        try set(descriptor, [
            "name": spec.name,
            "maxPixelsWide": UInt32(spec.width * scale),
            "maxPixelsHigh": UInt32(spec.height * scale),
            "sizeInMillimeters": NSValue(size: spec.sizeInMillimeters),
            "productID": UInt32(0x5744),   // "WD"
            "vendorID": UInt32(0x3456),
            "serialNum": UInt32(1),
        ])
        try call(descriptor, "setDispatchQueue:", DispatchQueue.main)

        // CGVirtualDisplay(descriptor:)
        let initSelector = NSSelectorFromString("initWithDescriptor:")
        guard class_getInstanceMethod(displayClass, initSelector) != nil, let blank = class_createInstance(displayClass, 0) as AnyObject? else {
            throw VirtualDisplayError(message: "虛擬螢幕的建立介面和預期不同，無法建立。")
        }
        typealias InitWithDescriptor = @convention(c) (AnyObject, Selector, AnyObject) -> AnyObject?
        let initWithDescriptor = unsafeBitCast(class_getMethodImplementation(displayClass, initSelector), to: InitWithDescriptor.self)
        guard let created = initWithDescriptor(blank, initSelector, descriptor) as? NSObject else {
            throw VirtualDisplayError(message: "系統拒絕建立虛擬螢幕。")
        }

        // 模式：邏輯解析度 × 更新率；hiDPI = 1 代表 2x。
        let modeSelector = NSSelectorFromString("initWithWidth:height:refreshRate:")
        guard class_getInstanceMethod(modeClass, modeSelector) != nil, let blankMode = class_createInstance(modeClass, 0) as AnyObject? else {
            throw VirtualDisplayError(message: "虛擬螢幕的解析度介面和預期不同，無法設定。")
        }
        typealias InitMode = @convention(c) (AnyObject, Selector, UInt, UInt, Double) -> AnyObject?
        let initMode = unsafeBitCast(class_getMethodImplementation(modeClass, modeSelector), to: InitMode.self)
        guard let mode = initMode(blankMode, modeSelector, UInt(spec.width), UInt(spec.height), spec.refreshRate) else {
            throw VirtualDisplayError(message: "無法建立虛擬螢幕的解析度。")
        }
        let settings = settingsClass.init()
        try set(settings, ["hiDPI": UInt32(spec.hiDPI ? 1 : 0), "modes": [mode]])

        let applySelector = NSSelectorFromString("applySettings:")
        guard class_getInstanceMethod(displayClass, applySelector) != nil else {
            throw VirtualDisplayError(message: "虛擬螢幕的設定介面和預期不同，無法套用解析度。")
        }
        typealias Apply = @convention(c) (AnyObject, Selector, AnyObject) -> Bool
        let apply = unsafeBitCast(class_getMethodImplementation(displayClass, applySelector), to: Apply.self)
        guard apply(created, applySelector, settings) else {
            throw VirtualDisplayError(message: "系統沒有接受這個虛擬螢幕的解析度。")
        }

        display = created
        guard let id = displayID, id != 0 else {
            display = nil
            throw VirtualDisplayError(message: "虛擬螢幕建立後沒有取得顯示器編號。")
        }
        return id
    }

    /// 放掉最後一個參照，系統就會移除虛擬螢幕。
    func destroy() {
        display = nil
    }

    // MARK: 私有介面的安全呼叫

    /// 用 KVC 設定屬性。先確認 setter 存在：不存在就丟錯誤，而不是讓 KVC 丟出會崩潰的例外。
    private func set(_ object: NSObject, _ values: [String: Any]) throws {
        for (key, value) in values {
            let setter = NSSelectorFromString("set" + key.prefix(1).uppercased() + key.dropFirst() + ":")
            guard object.responds(to: setter) else {
                throw VirtualDisplayError(message: "虛擬螢幕的屬性「\(key)」不存在，系統內部介面可能已經改變。")
            }
            object.setValue(value, forKey: key)
        }
    }

    private func call(_ object: NSObject, _ selector: String, _ argument: Any) throws {
        let sel = NSSelectorFromString(selector)
        guard object.responds(to: sel) else {
            throw VirtualDisplayError(message: "虛擬螢幕缺少方法「\(selector)」，系統內部介面可能已經改變。")
        }
        _ = object.perform(sel, with: argument)
    }
}
