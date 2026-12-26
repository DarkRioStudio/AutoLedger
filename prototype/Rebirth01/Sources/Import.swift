import Foundation
import ImageIO
import PDFKit

enum Sample: String, CaseIterable, Sendable {
    case payment, folio, coffee

    var ext: String { self == .folio ? "pdf" : "png" }
    var url: URL? { Bundle.main.url(forResource: rawValue, withExtension: ext) }

    // Only a bundled image can fall back to this short transcript, never an imported file.
    var transcript: String? {
        switch self {
        case .payment: return "Harbour House\nPayment successful\nCAD 186.40\n2026-12-18"
        case .coffee: return "Willow Cafe\nSAMPLE RECEIPT\n2026-12-19\nLatte 22.00\nButter croissant 16.50\nTOTAL CNY 38.50"
        case .folio: return nil
        }
    }
}

enum Input: Sendable {
    case sample(Sample)
    case file(URL)
    case photo(Data)

    var isSample: Bool {
        if case .sample = self { return true }
        return false
    }
}

enum Importer {
    static let capacity = 32 * 1024 * 1024

    static func read(_ sources: [Input], useSampleText: Bool = false) throws -> [Draft] {
        var total = 0
        return try sources.map { source in
            try autoreleasepool {
                try Task.checkCancellation()
                let data: Data
                let name: String
                var sample: Sample?
                switch source {
                case let .file(url):
                    let opened = url.startAccessingSecurityScopedResource()
                    defer { if opened { url.stopAccessingSecurityScopedResource() } }
                    if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > capacity - total {
                        throw BookError.tooLarge
                    }
                    data = try Data(contentsOf: url)
                    name = url.lastPathComponent
                case let .sample(value):
                    guard let url = value.url else { throw BookError.unreadable }
                    sample = value
                    name = url.lastPathComponent
                    data = try Data(contentsOf: url)
                case let .photo(value):
                    data = value
                    name = "Photo"
                }
                total += data.count
                guard total <= capacity else { throw BookError.tooLarge }
                let pdf = data.starts(with: "%PDF-".utf8)
                if pdf {
                    guard let doc = PDFDocument(data: data), !doc.isLocked, doc.pageCount > 0 else { throw BookError.unreadable }
                    guard doc.pageCount <= 12 else { throw BookError.tooLarge }
                } else {
                    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                          CGImageSourceGetCount(source) > 0 else { throw BookError.unreadable }
                }

                var proof = Proof(name: name, data: data, isPDF: pdf, isSample: sample != nil)
                var fields = useSampleText && sample?.transcript != nil ? nil : try? Recognition.read(data: data, pdf: pdf)
                if fields == nil, let text = sample?.transcript {
                    fields = Recognition.parse(text)
                    proof.usedTranscript = true
                }
                proof.isFolio = fields?.isFolio ?? false
                var draft = Draft.blank
                draft.entry.merchant = fields?.merchant ?? ""
                draft.entry.currency = fields?.currency ?? ""
                draft.entry.amount = fields?.amount ?? 0
                draft.entry.date = fields?.date ?? Date()
                draft.entry.proofs = [proof]
                if proof.isFolio { draft.entry.category = .hotel }
                else if draft.entry.merchant.localizedCaseInsensitiveContains("cafe") { draft.entry.category = .food }
                draft.dateMissing = fields?.date == nil
                draft.multiple = fields?.isMultiple ?? false
                draft.unreadable = fields?.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
                return draft
            }
        }
    }
}

extension Book {
    var size: Int {
        (entries.flatMap(\.proofs) + inbox.flatMap(\.entry.proofs)).reduce(0) { $0 + $1.data.count }
    }
}

struct LocalStorage {
    let file: URL

    static var application: LocalStorage {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return LocalStorage(file: support.appendingPathComponent("studio.darkrio.AutoLedger.Rebirth01/book.plist"))
    }

    func load() throws -> Book {
        if !FileManager.default.fileExists(atPath: file.path) { return Book() }
        return try PropertyListDecoder().decode(Book.self, from: Data(contentsOf: file))
    }

    func save(_ book: Book) throws {
        guard book.size <= Importer.capacity else { throw BookError.tooLarge }
        var directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        #if os(iOS)
        try encoder.encode(book).write(to: file, options: [.atomic, .completeFileProtection])
        #else
        try encoder.encode(book).write(to: file, options: .atomic)
        #endif
    }
}
