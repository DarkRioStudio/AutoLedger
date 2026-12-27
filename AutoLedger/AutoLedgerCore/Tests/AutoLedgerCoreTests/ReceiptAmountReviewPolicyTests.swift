import XCTest
@testable import AutoLedgerCore

final class ReceiptAmountReviewPolicyTests: XCTestCase {
    func testSameAmountOnDifferentVisitsSurvivesOCRSimilarity() {
        let text = "支付成功\n¥26.80\n商户：云杉茶室\n交易时间2026/12/22 11:20\n模拟示例"
        let english = "Payment successful\nUSD 16.80\nMerchant: Juniper Cafe\n2026/12/22 11:20\nFictional sample"
        for (original, later) in [
            (text, text.replacingOccurrences(of: "/22", with: "/23")),
            (text, text.replacingOccurrences(of: "11:20", with: "11:50")),
            (text.replacingOccurrences(of: "22 11", with: "2211"),
             text.replacingOccurrences(of: "22 11", with: "2311")),
            (english, english.replacingOccurrences(of: "/22", with: "/23"))
        ] {
            XCTAssertGreaterThan(TextSimilarity.jaccard(original, later), 0.8)
            XCTAssertFalse(isOCRDuplicate(later, previous: original))
            XCTAssertTrue(isOCRDuplicate(later, previous: later))
        }
    }

    func testUncertainTimestampsDoNotBypassDuplicateProtection() {
        let text = "支付成功\n¥26.80\n商户：云杉茶室\n交易时间：2026/12/22 11:20:10\n模拟示例"
        let later = text.replacingOccurrences(of: "/22", with: "/23")
        XCTAssertTrue(isOCRDuplicate(text, previous: text + "。"))
        XCTAssertTrue(isOCRDuplicate(text, previous: text.replacingOccurrences(of: ":10", with: ":45")))
        XCTAssertTrue(isOCRDuplicate(text, previous: text.replacingOccurrences(of: "/22", with: "/32")))
        XCTAssertTrue(isOCRDuplicate(text, previous: text.replacingOccurrences(of: "11:20:10", with: "")))
        XCTAssertTrue(isOCRDuplicate(later + "\n2026/12/24 11:20", previous: text + "\n2026/12/24 11:20"))
        XCTAssertTrue(isOCRDuplicate(later, previous: text, source: .voiceIntent))
        XCTAssertTrue(isOCRDuplicate(later.replacingOccurrences(of: "交易时间", with: "活动截止"),
                                     previous: text.replacingOccurrences(of: "交易时间", with: "活动截止")))
    }

    private func isOCRDuplicate(_ text: String, previous: String, source: ImageSource = .shortcutIntent) -> Bool {
        let id = UUID()
        let record = ImportDebugRecord(stage: .persisted, source: .manual, imageSource: source,
                                       rawText: previous, summary: "", transactionID: id)
        return ImportDuplicateDetector.hasOCRTextDuplicate(
            rawText: text, debugRecords: [record], activeTransactionIDs: [id], imageSource: source
        )
    }

    func testClearChinesePaymentStaysAutomatic() {
        XCTAssertFalse(requiresReview(
            amount: 18.60,
            text: "海港小馆\n支付成功\n¥18.60\n商户：海港小馆",
            merchant: "海港小馆",
            currency: "CNY"
        ))
    }

    func testClearEnglishPaymentStaysAutomatic() {
        XCTAssertFalse(requiresReview(
            amount: 186.40,
            text: "Harbour House\nPayment successful\nCAD 186.40\nStatus Completed",
            merchant: "Harbour House",
            currency: "CAD"
        ))
    }

    func testChinesePaymentLayoutsKeepAutomaticEntry() {
        XCTAssertFalse(requiresReview(
            amount: 12.50,
            text: "交易成功\n商户：海港小馆\n￥12.50",
            merchant: "海港小馆",
            currency: "CNY"
        ))
        XCTAssertFalse(requiresReview(
            amount: 38.50,
            text: "支付成功\n商家：Willow Cafe\n-38.50",
            merchant: "Willow Cafe"
        ))
    }

    func testMismatchedTotalRequiresConfirmation() {
        XCTAssertTrue(requiresReview(
            amount: 38.59,
            text: "Willow Cafe\nTOTAL CNY 38.50\nCARD PAYMENT",
            merchant: "Willow Cafe",
            currency: "CNY"
        ))
    }

    func testCoffeePaperReceiptAlwaysRequiresConfirmation() {
        let diagnostics = ReceiptParseDiagnostics(
            isMultiItemReceipt: true, totalMatched: true, merchantCandidate: "Willow Cafe",
            totalCandidates: [38.50], itemLineCount: 2, rule: "receipt_total_priority"
        )
        XCTAssertTrue(requiresReview(
            amount: 38.50,
            text: "Willow Cafe\nLatte 22.00\nButter croissant 16.50\nTOTAL CNY 38.50\nCARD PAYMENT",
            merchant: "Willow Cafe",
            currency: "CNY",
            diagnostics: diagnostics
        ))
    }

    func testLowOCRConfidenceAndMultipleReceiptsRequireConfirmation() {
        XCTAssertTrue(requiresReview(amount: 18.60, text: "支付成功\n¥18.60", minimumConfidence: 0.60))
        XCTAssertTrue(requiresReview(amount: 18.60, text: "支付成功\n¥18.60", multiple: true))
    }

    func testRefundAndUnpaidAmountsRequireConfirmation() {
        XCTAssertTrue(requiresReview(amount: 186.40, text: "Payment successful\nCAD 186.40\nRefund successful"))
        XCTAssertTrue(requiresReview(amount: 186.40, text: "Amount due\nCAD 186.40"))
    }

    func testConflictingCurrencyAndDiscountRequireConfirmation() {
        XCTAssertTrue(requiresReview(amount: 186.40, text: "Payment successful\nUSD 186.40", currency: "CAD"))
        XCTAssertTrue(requiresReview(amount: 14.32, text: "支付成功\n¥14.32\n优惠 ¥3.00"))
    }

    func testOrderNumberIsNotPaymentEvidence() {
        XCTAssertTrue(requiresReview(amount: 18.60, text: "支付成功\n订单号 20261218001"))
    }

    func testRepeatedSamePaymentValueIsAllowedButConflictingValueIsNot() {
        XCTAssertFalse(requiresReview(
            amount: 18.60,
            text: "支付成功 ¥18.60\nPayment successful ¥18.60"
        ))
        XCTAssertTrue(requiresReview(
            amount: 18.60,
            text: "支付成功\n¥18.60\nTOTAL CNY 19.60"
        ))
    }

    func testTimeAndOrderNumberCannotSupportAutomaticAmount() {
        XCTAssertTrue(requiresReview(
            amount: 12.50,
            text: "交易成功\n10:31\n订单号 20261218001"
        ))
    }

    func testOriginalPriceAndOrderAmountCannotSilentlyOverridePaidAmount() {
        for other in ["订单金额 ¥100", "原价 ¥100", "应付 100.00", "商品金额 ￥100", "预授权"] {
            XCTAssertTrue(requiresReview(amount: 80, text: "支付成功 ¥80\n\(other)"))
        }
        XCTAssertTrue(requiresReview(amount: 10, text: "交易成功\n10:31"))
        XCTAssertTrue(requiresReview(amount: 80, text: "支付成功\n订单号 80"))
        XCTAssertTrue(requiresReview(amount: 80, text: "支付成功\n¥80.002"))
    }

    func testUnknownCurrencyAndMixedSymbolsNeedReview() {
        XCTAssertTrue(requiresReview(amount: 18.60, text: "支付成功\n$18.60", currency: nil))
        XCTAssertTrue(requiresReview(amount: 18.60, text: "支付成功\n$18.60", currency: "CNY"))
        XCTAssertTrue(requiresReview(amount: 18.60, text: "支付成功\nCNY 18.60\n$18.60"))
        XCTAssertTrue(requiresReview(amount: 18.60, text: "Payment successful\n$18.60", currency: "USD"))
        XCTAssertTrue(requiresReview(amount: 18.60, text: "Payment successful\n¥18.60", currency: "USD"))
        XCTAssertFalse(requiresReview(amount: 18.60, text: "Payment successful\nUS$18.60", currency: "USD"))
    }

    func testForeignCurrencyCannotBePostedOneToOne() {
        let text = "Payment successful\nCAD 18.60"
        let receipt = ImportedReceipt(source: .manual, merchant: "Cafe", amount: 18.60, currencyCode: "CAD",
                                      occurredAt: Date(), rawText: text, summary: "", confidence: 0.9, suggestedCategory: .other)
        XCTAssertFalse(ReceiptAmountReviewPolicy.canPostWithoutConversion(receipt, rawText: text, ledgerCurrency: "USD"))
        XCTAssertTrue(ReceiptAmountReviewPolicy.canPostWithoutConversion(receipt, rawText: text, ledgerCurrency: "CAD"))
    }

    func testDuplicateCandidatesStayInOneLedgerAndCurrency() {
        let now = Date()
        func item(_ ledger: String, _ currency: String) -> Transaction {
            Transaction(merchant: "Cafe", amount: 18.60, occurredAt: now, category: .other, source: .manual,
                        note: "", ledgerID: ledger, ledgerCurrencyCode: currency)
        }
        let original = item("A", "CNY")
        let all = [original, item("B", "CNY"), item("A", "USD")]
        XCTAssertEqual(ImportDuplicateDetector.candidates(all, ledgerID: "A", currencyCode: "CNY", ledgerCurrency: "CNY"), [original])
    }

    func testSecondPassNeedsTheSameUniqueAmountAndCannotOverrideConflicts() {
        let match = ReceiptAmountReviewPolicy.matchesSecondReading
        XCTAssertFalse(match(26.8, ["Order 2680", "26.81"]))
        XCTAssertFalse(match(26.8, ["26.80", "2.00"]))
        XCTAssertTrue(match(26.8, ["· 26.80", "2026/12/22 11:20"]))
        let clear = "支付成功\n¥26.80"
        XCTAssertFalse(requiresReview(amount: 26.8, text: clear, minimumConfidence: 0.5, corroborated: true))
        XCTAssertTrue(requiresReview(amount: 26.8, text: clear, minimumConfidence: 0.49, corroborated: true))
        XCTAssertTrue(requiresReview(amount: 26.8, text: clear + "\n订单金额 ¥33", minimumConfidence: 0.5, corroborated: true))
        XCTAssertTrue(requiresReview(amount: 26.8, text: clear, minimumConfidence: 0.5, multiple: true, corroborated: true))
    }

    private func requiresReview(
        amount: Double,
        text: String,
        merchant: String = "Harbour House",
        currency: String? = "CNY",
        minimumConfidence: Float = 0.95,
        multiple: Bool = false,
        corroborated: Bool = false,
        diagnostics: ReceiptParseDiagnostics? = nil
    ) -> Bool {
        let receipt = ImportedReceipt(
            source: .manual, merchant: merchant, amount: amount, currencyCode: currency,
            occurredAt: Date(), rawText: text, summary: "test", confidence: 0.90,
            suggestedCategory: .other, parseDiagnostics: diagnostics
        )
        return ReceiptAmountReviewPolicy.requiresConfirmation(
            for: receipt, rawText: text, minimumConfidence: minimumConfidence, multipleReceipts: multiple, corroborated: corroborated
        )
    }
}
