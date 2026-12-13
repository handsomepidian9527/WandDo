import CoreGraphics
import Foundation
import Vision
import WandDoCore

/// 本機人臉防護用的 Vision 運算。全部在鏡頭執行緒上、對現有的鏡頭影格做，離線、不存任何照片。
///
/// - `VNDetectFaceRectanglesRequest`：有幾張臉、頭部轉角。很小的臉（背景的人）不算，只算靠近鏡頭的臉。
/// - `VNGenerateImageFeaturePrintRequest`：只在啟用認主、或註冊時，對臉部裁切區域算特徵向量。
///   特徵向量不是照片，也不能還原成照片；它只用來和已註冊的樣本比距離。
struct FaceCheckSettings: Sendable {
    /// 是否做臉部檢查（臉部重疊忽略也需要）。
    var enabled = false
    var interval: TimeInterval = 0.75
    /// 啟用認主：需要為臉計算與樣本的距離。
    var wantsOwnerDistance = false
    /// 已註冊樣本的封存資料（`VNFeaturePrintObservation`）。
    var templates: [Data] = []
}

struct FaceCheckResult: Sendable {
    var faces: [FaceReading]
    var faceBoxes: [CGRect]
    var summary: FaceSummary
    /// 註冊精靈要求擷取時，這次擷取到的特徵向量（封存資料）。
    var enrollmentSample: Data?
}

final class FaceChecker: @unchecked Sendable {
    /// 臉的寬度（佔畫面寬度的比例）小於這個值就不算（背景裡走過的人）。
    static let minimumFaceWidth = VisionHandAdapter.minimumFaceWidth

    private var cachedTemplates: [VNFeaturePrintObservation] = []
    private var cachedTemplateData: [Data] = []

    /// - Parameters:
    ///   - captureEnrollment: 註冊精靈要求擷取一筆樣本（恰好一張臉時才會擷取）。
    func check(pixelBuffer: CVPixelBuffer, settings: FaceCheckSettings, captureEnrollment: Bool) -> FaceCheckResult? {
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        let detect = VNDetectFaceRectanglesRequest()
        do { try handler.perform([detect]) } catch { return nil }

        let observations = (detect.results ?? []).filter { $0.boundingBox.width >= Self.minimumFaceWidth }
        var faces = observations.map { obs -> FaceReading in
            FaceReading(yawDegrees: obs.yaw.map { $0.doubleValue * 180 / .pi }, ownerDistance: nil)
        }

        if settings.wantsOwnerDistance, !observations.isEmpty {
            refreshTemplates(settings.templates)
            if !cachedTemplates.isEmpty {
                for (i, obs) in observations.enumerated().prefix(3) {
                    guard let print = featurePrint(of: obs.boundingBox, handler: handler) else { continue }
                    let distances = cachedTemplates.compactMap { template -> Float? in
                        var d: Float = 0
                        return (try? template.computeDistance(&d, to: print)) != nil ? d : nil
                    }
                    faces[i].ownerDistance = FaceOwnerMatcher.bestDistance(distances)
                }
            }
        }

        var sample: Data?
        if captureEnrollment, observations.count == 1,
           let print = featurePrint(of: observations[0].boundingBox, handler: handler) {
            sample = try? NSKeyedArchiver.archivedData(withRootObject: print, requiringSecureCoding: true)
        }
        return FaceCheckResult(faces: faces, faceBoxes: observations.map(\.boundingBox), summary: VisionHandAdapter.faceSummary(observations), enrollmentSample: sample)
    }

    /// 只對臉部區域（稍微放大）算特徵向量。
    private func featurePrint(of box: CGRect, handler: VNImageRequestHandler) -> VNFeaturePrintObservation? {
        let request = VNGenerateImageFeaturePrintRequest()
        request.regionOfInterest = box.insetBy(dx: -box.width * 0.15, dy: -box.height * 0.15)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        request.imageCropAndScaleOption = .scaleFill
        do { try handler.perform([request]) } catch { return nil }
        return request.results?.first
    }

    private func refreshTemplates(_ data: [Data]) {
        guard data != cachedTemplateData else { return }
        cachedTemplateData = data
        cachedTemplates = data.compactMap {
            try? NSKeyedUnarchiver.unarchivedObject(ofClass: VNFeaturePrintObservation.self, from: $0)
        }
    }
}
