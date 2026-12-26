import Foundation
import XCTest
@testable import Rebirth

final class RecognitionTests: XCTestCase {
    func testEnglishPaymentExtractsFirstLineMerchantAmountCurrencyAndDate() throws {
        let value = Recognition.parse("Harbour House\nPayment successful\nCAD 186.40\n2026-12-18")
        XCTAssertEqual(value.merchant, "Harbour House")
        XCTAssertEqual(value.amount, Decimal(string: "186.40"))
        XCTAssertEqual(value.currency, "CAD")
        assertLocalDay(value.date, year: 2026, month: 12, day: 18)
        XCTAssertFalse(value.isFolio)
        XCTAssertFalse(value.isMultiple)
    }

    func testHotelFolioUsesTotalRatherThanRoomOrZeroBalance() {
        let value = Recognition.parse("HARBOUR HOUSE\nHOTEL FOLIO\nRoom 160.00\nTax 26.40\nTotal CAD 186.40\nBalance 0.00\n2026-12-18")
        XCTAssertEqual(value.merchant, "HARBOUR HOUSE")
        XCTAssertEqual(value.amount, Decimal(string: "186.40"))
        XCTAssertEqual(value.currency, "CAD")
        XCTAssertTrue(value.isFolio)
    }

    func testChinesePaymentAndCurrency() {
        let value = Recognition.parse("海港小馆\n支付成功\n¥ 88.50\n2026-12-18")
        XCTAssertEqual(value.amount, Decimal(string: "88.50"))
        XCTAssertEqual(value.currency, "CNY")
        XCTAssertEqual(value.merchant, "海港小馆")
    }

    func testRefundIsLeftForManualEntry() {
        let value = Recognition.parse("Harbour House\nPayment successful CAD 186.40\nFully refunded\n2026-12-18")
        XCTAssertNil(value.amount)
        XCTAssertEqual(value.merchant, "")
    }

    func testMultiplePaymentsAreNotCollapsedIntoOne() {
        let value = Recognition.parse("Harbour House\nPayment successful\nCAD 10.00\nPayment successful\nCAD 12.00")
        XCTAssertTrue(value.isMultiple)
        XCTAssertNil(value.amount)
        XCTAssertEqual(value.merchant, "")
    }

    func testMissingCurrencyAndDateRemainUnset() {
        let value = Recognition.parse("Harbour House\nPayment successful\n186.40")
        XCTAssertEqual(value.amount, Decimal(string: "186.40"))
        XCTAssertNil(value.currency)
        XCTAssertNil(value.date)
    }

    func testReceiptPrioritizesTotalOverLineItemsAndDate() {
        let value = Recognition.parse("Coffee Corner\nLatte 5.00\nBeans 28.50\nTotal CNY 38.50\nOrder 20261218001\n2026-12-18")
        XCTAssertEqual(value.amount, Decimal(string: "38.50"))
        XCTAssertEqual(value.currency, "CNY")
        assertLocalDay(value.date, year: 2026, month: 12, day: 18)
    }

    func testHotelPaymentAndPaidWordsDoNotMeanMultipleReceipts() {
        let value = Recognition.parse("HARBOUR HOUSE\nHOTEL FOLIO\nPayment method: card\nPaid\nTotal CAD 1,186.40\nBalance 0.00")
        XCTAssertFalse(value.isMultiple)
        XCTAssertEqual(value.amount, Decimal(string: "1186.40"))
    }

    func testUnpaidAndIsolatedDollarDoNotCreateExpenseOrUSD() {
        let value = Recognition.parse("Harbour House\nAmount due\n$ 186.40\n2026-12-18")
        XCTAssertNil(value.amount)
        XCTAssertNil(value.currency)
    }

    func testIsolatedDollarDoesNotInventUSDForCanadianPayment() {
        let value = Recognition.parse("Harbour House\nPayment successful\n$ 186.40")
        XCTAssertEqual(value.amount, Decimal(string: "186.40"))
        XCTAssertNil(value.currency)
    }

    func testPaymentDoesNotTreatDateAsAmount() {
        let value = Recognition.parse("Harbour House\nPayment successful\n2026-12-18\nOrder 8839201")
        XCTAssertNil(value.amount)
    }

    func testFractionsRefundAndConflictingTotalsRequireAttention() {
        XCTAssertEqual(Recognition.parse("Willow Cafe\nTotal: EUR 38,50").amount, Decimal(string: "38.50"))
        XCTAssertEqual(Recognition.parse("Willow Cafe\nTotal EUR 1.238,50").amount, Decimal(string: "1238.50"))
        XCTAssertNil(Recognition.parse("Willow Cafe\nTotal EUR -38.50").amount)
        XCTAssertNil(Recognition.parse("Willow Cafe\nTotal CAD 38.50\nTotal CAD 31.20").amount)
        XCTAssertNil(Recognition.parse("Willow Cafe\nTotal CAD 38.50\nConverted USD 26.00").currency)
        XCTAssertNil(Recognition.parse("Harbour House\nHOTEL FOLIO\nTotal CAD 38.50\nBalance due 22.00").amount)
        XCTAssertNil(Recognition.parse("Harbour House\nPayment successful\nOrder 12345").amount)
        XCTAssertNil(Recognition.parse("海港小馆\n支付成功\n实付 CNY 38.50\n部分退款").amount)
        XCTAssertNil(Recognition.parse("海港小馆\n支付成功\n实付 CNY 38.50\n2026-02-30").date)
        XCTAssertNil(Recognition.parse("Willow Cafe\nTotal ¥ 700").currency)
    }

    func testArrivalAndChargeDatesAreNotInterchangeable() {
        let text = "Harbour House\nHotel Folio\nArrival 2026-12-17\nPaid 2026-12-18\nTotal CAD 186.40"
        XCTAssertNil(Recognition.parse(text).date)
        XCTAssertNotNil(Recognition.parse(text.replacingOccurrences(of: "12-17", with: "12-18")).date)
    }

    private func assertLocalDay(_ date: Date?, year: Int, month: Int, day: Int) {
        let components = Calendar.current.dateComponents([.year, .month, .day], from: try! XCTUnwrap(date))
        XCTAssertEqual(components.year, year)
        XCTAssertEqual(components.month, month)
        XCTAssertEqual(components.day, day)
    }
}
