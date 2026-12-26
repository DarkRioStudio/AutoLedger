import XCTest
import PDFKit
@testable import Rebirth

final class LedgerTests: XCTestCase {
    private let day = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 18))!
    private func draft(_ folio: Bool = false, name: String = "Harbour House", code: String = "CAD", tag: UInt8 = 1) -> Draft {
        Draft(entry: Entry(merchant: name, amount: Decimal(string: "186.40")!, currency: code, date: day,
                           category: folio ? .hotel : .other,
                           proofs: [Proof(name: "Sample", data: Data([folio ? 1 : 0, tag]), isPDF: folio, isFolio: folio)]))
    }

    func testGroupsMatchingFolioInEitherOrderOnly() throws {
        let payment = draft(), folio = draft(true, name: "HARBOUR   HOUSE")
        for pair in [[payment, folio], [folio, payment]] {
            var book = Book()
            XCTAssertEqual(book.stage(pair), 0)
            XCTAssertEqual(book.inbox.count, 1)
            XCTAssertTrue(book.entries.isEmpty)
            let first = try XCTUnwrap(book.inbox.first)
            XCTAssertEqual(first.entry.merchant, "Harbour House")
            XCTAssertEqual(first.entry.proofs.count, 2)
            XCTAssertEqual(first.entry.category, .hotel)
            try book.post(first.entry)
            XCTAssertTrue(book.inbox.isEmpty)
            XCTAssertEqual(Entry.totals(book.entries).first?.amount, payment.entry.amount)
            XCTAssertEqual(book.stage(pair), 2)
            XCTAssertTrue(book.inbox.isEmpty)
        }
    }

    func testDoesNotPairTwoPaymentsOrUnknownDateOrCurrencyMismatch() {
        var unknown = draft(true)
        unknown.dateMissing = true
        var differentAmount = draft(true)
        differentAmount.entry.amount = 186
        var otherDay = draft(true)
        otherDay.entry.date = Calendar.current.date(byAdding: .day, value: 1, to: day)!
        for alternative in [draft(tag: 2), unknown, differentAmount, otherDay, draft(true, name: "Another House"), draft(true, code: "USD")] {
            XCTAssertEqual(Draft.grouped([draft(), alternative]).count, 2)
        }
    }

    func testSplitRestoresTwoOriginalDraftsAndAttachDoesNotDoubleTotal() throws {
        let payment = draft(), folio = draft(true)
        var book = Book()
        _ = book.stage([payment, folio])
        book.split(try XCTUnwrap(book.inbox.first))
        XCTAssertEqual(book.inbox, [payment, folio])
        try book.post(payment.entry)
        try book.post(folio.entry, attachingTo: payment.id)
        XCTAssertTrue(book.inbox.isEmpty)
        XCTAssertEqual(book.entries.count, 1)
        XCTAssertEqual(book.entries[0].proofs.count, 2)
        XCTAssertEqual(book.entries[0].amount, payment.entry.amount)
    }

    func testNeverChoosesBetweenThreePlausibleSources() throws {
        let choices = [draft(), draft(true), draft(tag: 4)]
        XCTAssertEqual(Draft.grouped(choices), choices)
        var book = Book()
        _ = book.stage(choices)
        for item in choices { try book.post(item.entry) }
        XCTAssertEqual(book.entries.count, 3)
        XCTAssertEqual(Entry.totals(book.entries).first?.amount, Decimal(string: "559.20"))
    }

    func testSampleTranscriptIsLabeledAndStillParsesTheRealFolio() throws {
        let samples = try Importer.read([.sample(.payment), .sample(.folio)], useSampleText: true)
        XCTAssertEqual(samples.map { $0.entry.proofs.first?.usedTranscript }, [true, false])
        XCTAssertEqual(Draft.grouped(samples).count, 1)
    }

    func testStoresACivilDayWithoutTheOriginalTimeZone() throws {
        let data = try JSONEncoder().encode(draft().entry)
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let printed = try XCTUnwrap(raw["date"] as? [String: Any])
        let components = try XCTUnwrap(printed["components"] as? [String: Any])
        XCTAssertNil(components["timeZone"])
        XCTAssertEqual(components["day"] as? Int, 18)
        let reopened = try JSONDecoder().decode(Entry.self, from: data)
        XCTAssertEqual(Calendar.current.component(.day, from: reopened.date), 18)
    }

    func testDuplicateByteInputCountedOnlyOnceAcrossPendingAndCommitted() throws {
        let one = draft()
        var book = Book()
        XCTAssertEqual(book.stage([one, one]), 1)
        XCTAssertEqual(book.stage([draft()]), 1)
        XCTAssertEqual(book.inbox.count, 1)
        try book.post(one.entry)
        XCTAssertEqual(book.stage([draft()]), 1)
        XCTAssertThrowsError(try book.post(draft(true, code: "USD").entry, attachingTo: one.id))
        XCTAssertEqual(book.entries.first?.proofs.count, 1)
    }

    func testMoneyAndCurrencyTotalsNeverUseFloatOrImplicitFX() throws {
        XCTAssertEqual(Money.read(" 38,50 "), Decimal(string: "38.50"))
        XCTAssertEqual(Money.read("100"), 100)
        for invalid in ["", "-", "1.234", "1,000.00", "55 USD", "nan", "+.2", "1e3"] {
            XCTAssertNil(Money.read(invalid))
        }
        var book = Book()
        try book.post(draft().entry)
        try book.post(draft(code: "USD").entry)
        XCTAssertEqual(Entry.totals(book.entries).map(\.currency), ["CAD", "USD"])
        XCTAssertThrowsError(try book.post(draft(code: "JPY").entry))
        XCTAssertThrowsError(try book.post(Draft.blank.entry))
        XCTAssertThrowsError(try book.post(draft(name: " ").entry))
        XCTAssertThrowsError(try book.post(draft(code: "").entry))
        XCTAssertEqual(book.entries.count, 2)
    }

    func testLocalRoundTripAndDetectUnreadableState() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LocalStorage(file: root.appendingPathComponent("lab.plist"))
        XCTAssertEqual(try store.load(), Book())
        var book = Book()
        _ = book.stage([draft(), draft(true)])
        try book.post(draft(code: "CNY", tag: 2).entry)
        try store.save(book)
        XCTAssertEqual(try store.load(), book)
        try Data("corrupt".utf8).write(to: store.file)
        XCTAssertThrowsError(try store.load())
        XCTAssertEqual(try Data(contentsOf: store.file), Data("corrupt".utf8))
    }

    @MainActor func testUndoRestoresInboxAfterSavingAndAfterRemoving() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = LocalStorage(file: root.appendingPathComponent("test.plist"))
        let pending = draft()
        let book = Book(inbox: [pending])
        try store.save(book)
        let desk = Desk(storage: store)
        desk.post(pending.entry)
        XCTAssertEqual(desk.book.entries.count, 1)
        desk.undo()
        XCTAssertEqual(try store.load(), book)
        desk.remove(pending.id)
        XCTAssertEqual(desk.book, Book())
        desk.undo()
        XCTAssertEqual(desk.book, book)
    }

    func testBundledDocumentsUseRealRecognitionAndExportSameLocalDay() throws {
        let drafts = try Importer.read([.sample(.payment), .sample(.folio), .sample(.coffee)])
        XCTAssertEqual(drafts.count, 3)
        for item in drafts {
            XCTAssertFalse(item.unreadable)
            XCTAssertFalse(item.dateMissing)
            XCTAssertFalse(item.multiple)
            XCTAssertFalse(try XCTUnwrap(item.entry.proofs.first).usedTranscript)
        }
        XCTAssertEqual(drafts[0].entry.merchant, "Harbour House")
        XCTAssertEqual(drafts[0].entry.amount, Decimal(string: "186.40"))
        XCTAssertEqual(drafts[1].entry.amount, Decimal(string: "186.40"))
        XCTAssertEqual(drafts[1].entry.currency, "CAD")
        XCTAssertEqual(drafts[2].entry.amount, Decimal(string: "38.50"))
        XCTAssertEqual(drafts[2].entry.currency, "CNY")
        var book = Book()
        _ = book.stage(drafts)
        XCTAssertEqual(book.inbox.count, 2)
        for item in book.inbox { try book.post(item.entry) }
        let csv = ArchiveExport.csv(book.entries)
        let text = String(decoding: csv, as: UTF8.self)
        XCTAssertTrue(text.contains("2026-12-18"))
        XCTAssertTrue(text.contains("2026-12-19"))
        XCTAssertFalse(text.contains("2026-12-17"))
        let files: [(String, String, Data)] = [
            ("Fictional-ledger.csv","public.comma-separated-values-text",csv),
            ("Fictional-ledger.pdf","com.adobe.pdf",try ArchiveExport.pdf(book.entries, chinese: true)),
            ("Fictional-ledger-EN.pdf","com.adobe.pdf",try ArchiveExport.pdf(book.entries, chinese: false))
        ]
        for (name, type, data) in files {
            if type == "com.adobe.pdf" {
                let document = try XCTUnwrap(PDFDocument(data: data))
                XCTAssertEqual(document.pageCount, 4)
                let first = try XCTUnwrap(document.page(at: 0)?.string)
                XCTAssertTrue(first.contains("2026-12-18"))
                XCTAssertTrue(first.contains("186.40"))
                XCTAssertTrue(first.contains("38.50"))
            }
            let evidence = XCTAttachment(data: data, uniformTypeIdentifier: type)
            evidence.name = name
            evidence.lifetime = .keepAlways
            add(evidence)
        }
    }

    func testExternalImageNeverUsesBundledTranscriptEvenWithSameName() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("payment.png")
        try Data("not an image".utf8).write(to: file)
        XCTAssertThrowsError(try Importer.read([.file(file)]))
    }
}

#if os(macOS)
import SwiftUI

final class DesktopPreviewTests: XCTestCase {
    @MainActor func testDesktopViewsUseTheSameLedgerAndNativeViews() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let storage = LocalStorage(file: folder.appendingPathComponent("preview.plist"))
        let desk = Desk(storage: storage)
        let size = NSSize(width: 920, height: 710)
        let host = NSHostingView(rootView: Workbench().environmentObject(desk)
            .environment(\.locale, desk.locale).environment(\.colorScheme, .light)
            .frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }

        func snapshot(_ title: String) async throws {
            try await Task.sleep(for: .milliseconds(350))
            host.layoutSubtreeIfNeeded()
            let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            let data = try XCTUnwrap(image.representation(using: .png, properties: [:]))
            XCTAssertGreaterThan(data.count, 10_000)
            let output = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            output.name = title
            output.lifetime = .keepAlways
            add(output)
        }

        try await snapshot("Mac-Home")
        desk.add([.sample(.payment), .sample(.folio)])
        while desk.busy { try await Task.sleep(for: .milliseconds(50)) }
        guard case let .review(draft) = desk.route else { return XCTFail("Missing review") }
        try await snapshot("Mac-Review")
        desk.post(draft.entry)
        XCTAssertEqual(try storage.load().entries.count, 1)
        try await snapshot("Mac-Archive")
    }
}
#endif
