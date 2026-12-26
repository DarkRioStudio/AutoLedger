import AutoLedgerCore
import Foundation
import PDFKit
import Vision

struct RecognizedFields: Equatable, Sendable {
    var merchant: String
    var amount: Decimal?
    var currency: String?
    var date: Date?
    var text: String
    var isFolio: Bool
    var isMultiple: Bool
}

enum Recognition {
    static func read(data: Data, pdf: Bool) throws -> RecognizedFields {
        let text: String
        if pdf {
            guard let document = PDFDocument(data: data) else {
                throw RecognitionError.unreadablePDF
            }
            text = (0..<document.pageCount)
                .compactMap { document.page(at: $0)?.string }
                .joined(separator: "\n")
        } else {
            text = try OCRService().recognizeText(from: data)
        }
        return parse(text)
    }

    static func parse(_ text: String) -> RecognizedFields {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = normalized.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let lowercased = normalized.lowercased()
        let parser = ReceiptParser()
        let isFolio = ["hotel folio", "folio", "酒店账单", "酒店水单"].contains { lowercased.contains($0) }
        let isMultiple = parser.detectMultipleReceipts(text: normalized) || hasRepeatedPaymentSuccess(in: lines)

        // A combined capture has no safe single transaction candidate.
        guard !isMultiple, !isRefunded(lowercased), !isUnpaid(lowercased) else {
            return RecognizedFields(
                merchant: "", amount: nil, currency: nil, date: date(in: normalized), text: normalized,
                isFolio: isFolio, isMultiple: isMultiple
            )
        }

        let currency = currency(in: normalized)
        let amount = paymentAmount(in: lines)
        let merchant = merchant(in: lines, parser: parser, text: normalized, isFolio: isFolio)
        return RecognizedFields(
            merchant: merchant,
            amount: amount,
            currency: currency,
            date: date(in: normalized),
            text: normalized,
            isFolio: isFolio,
            isMultiple: false
        )
    }

    private static func hasRepeatedPaymentSuccess(in lines: [String]) -> Bool {
        let markers = ["payment successful", "payment success", "支付成功", "付款成功", "交易成功"]
        return lines.filter { line in
            let lower = line.lowercased()
            return markers.contains { lower.contains($0) }
        }.count > 1
    }

    private static func isRefunded(_ text: String) -> Bool {
        ["refund", "退款", "交易取消", "已撤销", "voided", "cancelled", "canceled", "payment failed", "支付失败"].contains { text.contains($0) }
    }

    private static func isUnpaid(_ text: String) -> Bool {
        if ["pending", "unpaid", "waiting for payment", "待支付", "未付款", "待付款"].contains(where: text.contains) {
            return true
        }
        return text.components(separatedBy: .newlines).contains { line in
            (line.contains("amount due") || line.contains("balance due")) && decimal(in: line) != 0
        }
    }

    private static func merchant(in lines: [String], parser: ReceiptParser, text: String, isFolio: Bool) -> String {
        if let first = lines.first,
           isLikelyMerchant(first) {
            return first
        }
        if !isFolio,
           let receipt = parser.parse(text: text, source: .manual),
           receipt.merchant != "待确认商户" {
            return receipt.merchant
        }

        let excluded = ["payment", "successful", "receipt", "folio", "hotel", "room", "tax", "total", "balance", "date", "payment successful"]
        for line in lines {
            let folded = line.lowercased()
            guard !excluded.contains(where: { folded.contains($0) }),
                  !line.contains(where: { $0.isNumber }),
                  line.rangeOfCharacter(from: .letters) != nil else { continue }
            return line
        }
        return ""
    }

    private static func isLikelyMerchant(_ line: String) -> Bool {
        let folded = line.lowercased()
        let excluded = ["payment", "successful", "receipt", "folio", "hotel", "room", "tax", "total", "balance", "date"]
        return !excluded.contains(where: { folded.contains($0) }) &&
            !line.contains(where: { $0.isNumber }) &&
            line.rangeOfCharacter(from: .letters) != nil
    }

    private static func paymentAmount(in lines: [String]) -> Decimal? {
        let totals = ["grand total", "total", "总计", "合计", "实付", "实际支付", "支付金额", "amount paid"]
        let paid = ["payment successful", "payment success", "支付成功", "付款成功", "交易成功"]
        var candidates = Set<Decimal>()
        for (index, line) in lines.enumerated() {
            let lower = line.lowercased()
            guard !(["subtotal", "sub total", "before tax", "balance"].contains { lower.contains($0) }),
                  (totals + paid).contains(where: lower.contains) else { continue }
            let following = lines.indices.contains(index + 1) ? lines[index + 1] : ""
            let candidate = decimal(in: line) ?? (line.contains(where: \.isNumber) ? nil : decimal(in: following))
            if let candidate { candidates.insert(candidate) }
        }
        // Ambiguous, conflicting totals should be read from the original.
        return candidates.count == 1 ? candidates.first : nil
    }

    private static func decimal(in line: String) -> Decimal? {
        guard !line.contains(where: { "-−()年月日/".contains($0) }),
              !["order", "订单", "流水", "reference", "room", "tax", "日期"].contains(where: line.lowercased().contains) else { return nil }
        let numbers = line.components(separatedBy: CharacterSet(charactersIn: "0123456789.,").inverted)
            .filter { $0.contains(where: \.isNumber) }
        guard numbers.count == 1, let amount = numbers.first else { return nil }
        if amount.range(of: #"^[0-9]{1,3}(,[0-9]{3})+(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil {
            return Money.read(amount.replacingOccurrences(of: ",", with: ""))
        }
        if amount.range(of: #"^[0-9]{1,3}(\.[0-9]{3})+,[0-9]{1,2}$"#, options: .regularExpression) != nil {
            return Money.read(amount.replacingOccurrences(of: ".", with: ""))
        }
        return Money.read(amount)
    }

    private static func date(in text: String) -> Date? {
        let pattern = #"(?<![0-9])[0-9]{4}[-/][0-9]{1,2}[-/][0-9]{1,2}(?![0-9])"#
        if let expression = try? NSRegularExpression(pattern: pattern) {
            let matches = expression.matches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text))
            let days = Set(matches.compactMap { match -> Date? in
                guard let range = Range(match.range, in: text) else { return nil }
                return localCalendarDate(from: String(text[range]))
            })
            // A stay may list arrival, departure and payment. Don't pick the first date by accident.
            if !matches.isEmpty { return days.count == 1 ? days.first : nil }
        }
        let candidates = LedgerDateCandidateExtractor(localeIdentifier: Locale.current.identifier)
            .extractCandidates(from: text)
        let days = Set(candidates.compactMap { localCalendarDate(from: $0.rawText) })
        return days.count == 1 ? days.first : nil
    }

    private static func localCalendarDate(from value: String) -> Date? {
        let components = value.replacingOccurrences(of: "/", with: "-").split(separator: "-").compactMap { Int($0) }
        guard components.count == 3 else { return nil }
        var dateComponents = DateComponents()
        dateComponents.calendar = Calendar(identifier: .gregorian)
        dateComponents.timeZone = TimeZone.current
        dateComponents.year = components[0]
        dateComponents.month = components[1]
        dateComponents.day = components[2]
        guard let day = dateComponents.date else { return nil }
        let checked = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: day)
        guard [checked.year, checked.month, checked.day].compactMap({ $0 }) == components else { return nil }
        return day
    }

    private static func currency(in text: String) -> String? {
        let codes = Set(text.uppercased().components(separatedBy: CharacterSet.letters.inverted).filter(Money.common.contains))
        guard codes.count < 2 else { return nil }
        if let code = codes.first { return code }
        if let detected = ReceiptCurrencyDetector.detect(in: text), detected.evidence != "$", detected.evidence != "¥" {
            return detected.currencyCode
        }
        return currencyFromUnambiguousSymbol(in: text)
    }

    private static func currencyFromUnambiguousSymbol(in text: String) -> String? {
        if (text.contains("¥") || text.contains("￥")) && ["支付", "付款", "实付", "人民币"].contains(where: text.contains) { return "CNY" }
        if text.contains("€") { return "EUR" }
        if text.contains("£") { return "GBP" }
        return nil
    }
}

private enum RecognitionError: Error {
    case unreadablePDF
}
