import CoreGraphics
import Foundation
import PDFKit
import XCTest
@testable import Rebirth

final class ArchiveExportTests: XCTestCase {
    func testCSVPreservesColumnsAndEscapesQuotedMultilineMerchant() {
        let entry = Entry(
            merchant: "Harbour, \"House\"\nLobby",
            amount: Decimal(string: "186.40")!,
            currency: "CAD",
            date: localDate("2026-12-18"),
            category: .hotel,
            proofs: []
        )

        let result = String(decoding: ArchiveExport.csv([entry]), as: UTF8.self)

        XCTAssertTrue(result.hasPrefix("id,date,merchant,category,currency,amount,proof_count\n"))
        XCTAssertTrue(result.contains("\"Harbour, \"\"House\"\"\nLobby\""))
        XCTAssertTrue(result.contains(",\"CAD\",\"186.4\",\"0\"\n"))
        XCTAssertTrue(result.contains("2026-12-18"))
    }

    func testSpreadsheetTreatsAnOCRFormulaAsText() {
        let item = Entry(merchant: "=1+1", amount: 1, currency: "CNY", date: Date(), category: .other, proofs: [])
        XCTAssertTrue(String(decoding: ArchiveExport.csv([item]), as: UTF8.self).contains("'=1+1"))
    }

    func testPDFIncludesSummaryAndProofPages() throws {
        let image = try Data(contentsOf: XCTUnwrap(Sample.coffee.url))
        let proofPDF = try samplePDF()
        let entry = Entry(
            merchant: "Harbour House",
            amount: Decimal(string: "186.40")!,
            currency: "CAD",
            date: localDate("2026-12-18"),
            category: .hotel,
            proofs: [
                Proof(name: "receipt.png", data: image, isPDF: false),
                Proof(name: "folio.pdf", data: proofPDF, isPDF: true)
            ]
        )

        let data = try ArchiveExport.pdf([entry], chinese: false)
        let document = try XCTUnwrap(PDFDocument(data: data))

        XCTAssertGreaterThanOrEqual(document.pageCount, 3)
        XCTAssertTrue((document.string ?? "").contains("Harbour House"))
        XCTAssertTrue((document.string ?? "").contains("CAD"))
        XCTAssertTrue((document.string ?? "").contains("Travel Expense Archive"))
    }

    private func samplePDF() throws -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 160, height: 160)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            throw NSError(domain: "ArchiveExportTests", code: 1)
        }
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(gray: 0.2, alpha: 1))
        context.fill(CGRect(x: 20, y: 20, width: 120, height: 120))
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    private func localDate(_ value: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: value)!
    }
}
