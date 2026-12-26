import Foundation
import AutoLedgerCore
import Vision

public enum OCRServiceError: LocalizedError {
    case loadFailed
    case emptyText

    public var errorDescription: String? {
        switch self {
        case .loadFailed:
            return String(localized: "ocr.error.load_failed")
        case .emptyText:
            return String(localized: "ocr.error.empty_text")
        }
    }
}

/// OCR 识别结果，包含识别文本及单词级置信度指标。
public struct OCRResult: Sendable {
    /// 识别出的全部文本（行间以 "\n" 分隔）
    public let text: String
    /// 所有识别单词中置信度最低值（0–1）；值越低说明截图模糊或字符识别不确定
    public let minimumWordConfidence: Float
    /// For shortcut decisions, unrelated fine print must not turn a clear payment into a prompt.
    public let minimumAmountConfidence: Float
}

public struct OCRService: Sendable {
    private let recognitionLanguages: [String]

    public init(
        localeIdentifier: String? = Locale.autoupdatingCurrent.identifier,
        languagePackSet: LedgerRecognitionLanguagePackSet = .builtIn,
        recognitionLanguages: [String]? = nil
    ) {
        self.recognitionLanguages = recognitionLanguages ?? LedgerOCRLanguageHintResolver(
            localeIdentifier: localeIdentifier,
            languagePackSet: languagePackSet
        ).recognitionLanguages
    }

    /// 识别图片中的文本，同时返回最低单词置信度。
    /// 当 `minimumWordConfidence < 0.75` 时，建议将结果交由 LLM 二次验证金额字段。
    public func recognizeTextWithConfidence(from data: Data) throws -> OCRResult {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = recognitionLanguages

        let handler = VNImageRequestHandler(data: data)
        try handler.perform([request])

        let candidates = (request.results ?? []).compactMap { $0.topCandidates(1).first }
        let text = candidates
            .map(\.string)
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !text.isEmpty else {
            throw OCRServiceError.emptyText
        }

        let minConfidence = candidates.map(\.confidence).min() ?? 1.0
        let amountConfidence = candidates.lazy.filter {
            $0.string.range(of: #"(?:[¥￥$€£₩]\s*\d|\d[.,]\d{1,2}(?!\d)|[A-Z]{3}\s+\d|^[-−]?\d+$)"#,
                            options: .regularExpression) != nil
        }.map(\.confidence).min()
        return OCRResult(text: text, minimumWordConfidence: minConfidence,
                         minimumAmountConfidence: amountConfidence ?? minConfidence)
    }

    /// A second pass reads decimal digits without language correction. The response
    /// is supporting evidence only; it never replaces the merchant, currency or total.
    public nonisolated static func corroboratesShortcutAmount(_ amount: Double, in data: Data) -> Bool {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        do {
            try VNImageRequestHandler(data: data).perform([request])
        } catch {
            return false
        }
        let lines = (request.results ?? []).compactMap { observation -> String? in
            guard let candidate = observation.topCandidates(1).first, candidate.confidence >= 0.75 else { return nil }
            return candidate.string
        }
        return ReceiptAmountReviewPolicy.matchesSecondReading(amount, lines: lines)
    }

    /// 仅返回文本的简便方法（置信度不需要时使用）。
    public func recognizeText(from data: Data) throws -> String {
        try recognizeTextWithConfidence(from: data).text
    }
}
