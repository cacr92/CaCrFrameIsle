import CoreGraphics
import Foundation
import Vision

/// 本机 Vision 文字识别，只在用户请求时运行，不联网、不写盘。
enum LocalTextRecognizer {
    struct Line: Equatable, Sendable {
        let text: String
        let confidence: Float
        let box: CGRect
    }

    static func recognize(_ image: CGImage) async -> [Line] {
        await recognize(image, languages: ["zh-Hans", "zh-Hant", "en-US"])
    }

    static func recognize(_ image: CGImage, languages: [String]) async -> [Line] {
        guard !Task.isCancelled, image.width > 0, image.height > 0 else { return [] }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                if Task.isCancelled {
                    continuation.resume(returning: [])
                    return
                }
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.recognitionLanguages = languages
                request.usesLanguageCorrection = true
                request.revision = VNRecognizeTextRequestRevision3
                let handler = VNImageRequestHandler(cgImage: image, options: [:])
                do {
                    try handler.perform([request])
                } catch {
                    continuation.resume(returning: [])
                    return
                }
                let lines = (request.results ?? []).compactMap { observation -> Line? in
                    guard let candidate = observation.topCandidates(1).first else { return nil }
                    let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { return nil }
                    return Line(text: text, confidence: candidate.confidence, box: observation.boundingBox)
                }
                continuation.resume(returning: Task.isCancelled ? [] : lines)
            }
        }
    }

    static func text(_ image: CGImage) async -> String {
        await recognize(image).map(\.text).joined(separator: "\n")
    }
}
