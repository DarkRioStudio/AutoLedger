import Foundation

/// Keeps shortcut entry fast for clear single payments while routing unreliable
/// amounts to the system confirmation prompt. A correction requires importing in the app.
public enum ReceiptAmountReviewPolicy {
    public static func requiresConfirmation(
        for receipt: ImportedReceipt,
        rawText: String,
        minimumConfidence: Float,
        multipleReceipts: Bool,
        corroborated: Bool = false
    ) -> Bool {
        guard receipt.amount.isFinite, receipt.amount > 0 else { return true }
        guard receipt.confidence >= 0.7,
              minimumConfidence >= 0.75 || (minimumConfidence >= 0.5 && corroborated) else { return true }
        guard !multipleReceipts else { return true }

        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        guard !text.isEmpty,
              !containsAny(lower, terms: refundOrUnpaidTerms) else { return true }
        guard receipt.merchant.trimmingCharacters(in: .whitespacesAndNewlines) != "待确认商户",
              !receipt.merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return true }

        // A paper receipt has several real monetary values even when its total is
        // correct. Its review screen is the appropriate place to preserve context.
        if receipt.parseDiagnostics?.isMultiItemReceipt == true { return true }

        guard let currency = receipt.currencyCode?.uppercased(),
              canPostWithoutConversion(receipt, rawText: text, ledgerCurrency: currency) else { return true }
        // "$" may be USD, CAD or another dollar currency. Show the actual code before saving.
        if ReceiptCurrencyDetector.detect(in: text)?.evidence == "$" { return true }

        let evidence = labelledPaymentAmounts(in: text)
        guard !evidence.isEmpty, evidence.allSatisfy({ nearlyEqual($0, receipt.amount) }) else { return true }

        let otherAmounts = labelledAmounts(text, labels: otherAmountLabels, nextLine: true)
        if otherAmounts.contains(where: { !nearlyEqual($0, receipt.amount) }) { return true }
        return !hasCompletedPaymentSignal(in: lower)
    }

    /// Restrict the fallback to one unambiguous decimal value, never an integer
    /// embedded in an order ID, and keep every non-confidence check in force.
    public static func matchesSecondReading(_ amount: Double, lines: [String]) -> Bool {
        let pattern = #"(?<![\d.,])\d+\.\d{2}(?![\d.,])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let values = lines.flatMap { line in
            regex.matches(in: line, range: NSRange(line.startIndex..<line.endIndex, in: line))
                .compactMap { Range($0.range, in: line).flatMap { Double(line[$0]) } }
        }
        return !values.isEmpty && values.allSatisfy { nearlyEqual(amount, $0) }
    }

    private static let refundOrUnpaidTerms = [
        "退款", "已退款", "全额退款", "refund", "refunded", "voided", "reversed",
        "待支付", "未付款", "待付款", "未支付", "支付失败", "已撤销", "预授权", "payment failed", "not completed", "cancelled", "canceled", "payment pending", "unpaid", "amount due", "balance due"
    ]
    private static let completedPaymentTerms = [
        "支付成功", "付款成功", "交易成功", "payment successful", "payment success", "completed"
    ]
    private static let paymentLabels = [
        "支付成功", "付款成功", "交易成功", "payment successful", "payment success", "amount paid",
        "实付", "实际支付", "支付金额", "金额：", "金额:", "grand total", "total", "总计", "合计"
    ]
    private static let excludedTotalLabels = ["subtotal", "sub total", "balance"]
    private static let merchantLabels = ["商户", "商家", "merchant", "store"]
    private static let otherAmountLabels = [
        "应付", "优惠", "折扣", "立减", "原价", "订单金额", "商品金额", "优惠前", "小计",
        "coupon", "discount", "promotion", "order amount", "original price", "subtotal"
    ]
    private static let supportedCurrencyCodes = ["CNY", "RMB", "USD", "CAD", "HKD", "SGD", "AUD", "EUR", "GBP", "JPY", "KRW", "TWD", "MOP", "MYR", "THB", "CHF", "NZD", "AED"]

    private static func hasCompletedPaymentSignal(in text: String) -> Bool {
        containsAny(text, terms: completedPaymentTerms)
    }

    private static func containsAny(_ text: String, terms: [String]) -> Bool {
        terms.contains { text.contains($0) }
    }

    private static func labelledPaymentAmounts(in text: String) -> [Double] {
        labelledAmounts(text, labels: paymentLabels, nextLine: true, excluding: excludedTotalLabels)
    }

    private static func labelledAmounts(
        _ text: String,
        labels: [String],
        nextLine: Bool,
        excluding: [String] = []
    ) -> [Double] {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var amounts: [Double] = []
        for (index, line) in lines.enumerated() {
            let lower = line.lowercased()
            guard containsAny(lower, terms: labels),
                  !containsAny(lower, terms: excluding) else { continue }
            if let amount = amount(in: line) {
                amounts.append(amount)
            } else if nextLine, lines.indices.contains(index + 1), let amount = amount(in: lines[index + 1]) {
                amounts.append(amount)
            } else if nextLine,
                      lines.indices.contains(index + 2),
                      containsAny(lines[index + 1].lowercased(), terms: merchantLabels),
                      let amount = amount(in: lines[index + 2]) {
                // Some payment screens insert a merchant row between success and amount.
                amounts.append(amount)
            }
        }
        return amounts
    }

    private static func amount(in text: String) -> Double? {
        let lower = text.lowercased()
        guard !containsAny(lower, terms: ["订单号", "交易号", "流水号", "order id", "order no", "reference", "卡号"]),
              lower.range(of: #"\d[:：]\d|\d[-/]\d"#, options: .regularExpression) == nil else { return nil }
        let pattern = #"(?<![0-9.,])[-−]?((?:[0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)(?:\.[0-9]{1,2})?)(?![0-9.,])"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text))
        guard matches.count == 1, let match = matches.first,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        let number = String(text[range])
        guard number.contains(".") || ReceiptCurrencyDetector.detect(in: text) != nil else { return nil }
        return Double(number.replacingOccurrences(of: ",", with: ""))
    }

    /// The shortcut and extension cannot fetch or preview an FX quote. Never post
    /// a foreign amount 1:1. An unknown currency needs an explicit in-app check.
    public static func canPostWithoutConversion(_ receipt: ImportedReceipt, rawText: String, ledgerCurrency: String) -> Bool {
        guard receipt.amount.isFinite, receipt.amount > 0,
              abs(receipt.amount * 100 - (receipt.amount * 100).rounded()) < 0.00001,
              receipt.currencyCode?.uppercased() == ledgerCurrency,
              explicitCurrencyCodes(in: rawText).allSatisfy({ $0 == ledgerCurrency }) else { return false }
        if let detected = ReceiptCurrencyDetector.detect(in: rawText), detected.currencyCode != ledgerCurrency { return false }
        if rawText.contains("$") && !["USD", "CAD", "AUD", "HKD", "SGD", "NZD", "TWD", "MOP"].contains(ledgerCurrency) { return false }
        if (rawText.contains("¥") || rawText.contains("￥")) && !["JPY", "CNY"].contains(ledgerCurrency) { return false }
        if rawText.contains("€") && ledgerCurrency != "EUR" { return false }
        if rawText.contains("£") && ledgerCurrency != "GBP" { return false }
        return true
    }

    private static func explicitCurrencyCodes(in text: String) -> [String] {
        let upper = text.uppercased()
        var codes: [String] = []
        for code in supportedCurrencyCodes {
            let pattern = #"(?<![A-Z])"# + code + #"(?![A-Z])"#
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  regex.firstMatch(in: upper, range: NSRange(upper.startIndex..<upper.endIndex, in: upper)) != nil else { continue }
            let normalized = code == "RMB" ? "CNY" : code
            if !codes.contains(normalized) { codes.append(normalized) }
        }
        return codes
    }

    private static func nearlyEqual(_ lhs: Double, _ rhs: Double) -> Bool {
        abs(lhs - rhs) < 0.005
    }
}
