import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit

enum ArchiveExport {
    static func pdf(_ entries: [Entry], chinese: Bool) throws -> Data {
        let output = NSMutableData()
        let pageSize = CGSize(width: 595, height: 842) // A4 at 72 dpi
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        guard let consumer = CGDataConsumer(data: output as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw ArchiveExportError.cannotCreatePDF
        }

        let writer = PDFWriter(context: context, pageSize: pageSize, chinese: chinese)
        writer.startPage()
        writer.drawTitle(chinese ? "旅行支出凭证清单" : "Travel Expense Archive")
        writer.drawSubtitle(chinese ? "离线导出 · 仅包含已整理的本地记录" : "Offline export · organized local records")
        writer.drawSummary(entries)
        writer.drawTable(entries)

        for (entryIndex, entry) in entries.enumerated() where !entry.proofs.isEmpty {
            writer.startAttachmentSection(entry: entry, index: entryIndex + 1)
            for proof in entry.proofs {
                try writer.draw(proof: proof)
            }
        }
        writer.finish()
        return output as Data
    }

    static func csv(_ entries: [Entry]) -> Data {
        var rows = ["id,date,merchant,category,currency,amount,proof_count"]
        let formatter = isoDateFormatter
        for entry in entries {
            rows.append([
                entry.id.uuidString,
                formatter.string(from: entry.date),
                spreadsheetText(entry.merchant),
                entry.category.rawValue,
                entry.currency,
                NSDecimalNumber(decimal: entry.amount).stringValue,
                String(entry.proofs.count)
            ].map(csvField).joined(separator: ","))
        }
        return Data((rows.joined(separator: "\n") + "\n").utf8)
    }

    private static let isoDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    // Merchant names can come from OCR. Preserve formula-like names as text in spreadsheets.
    private static func spreadsheetText(_ value: String) -> String {
        let first = value.trimmingCharacters(in: .whitespacesAndNewlines).first
        if let first, "=+-@".contains(first) { return "'" + value }
        return value
    }

    private static func csvField(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

private enum ArchiveExportError: Error {
    case cannotCreatePDF
}

private final class PDFWriter {
    private let context: CGContext
    private let pageSize: CGSize
    private let chinese: Bool
    private var pageNumber = 0
    private var cursorY: CGFloat = 0
    private let margin: CGFloat = 42
    private let navy = CGColor(red: 0.04, green: 0.12, blue: 0.22, alpha: 1)
    private let teal = CGColor(red: 0.02, green: 0.52, blue: 0.53, alpha: 1)
    private let warmWhite = CGColor(red: 0.98, green: 0.97, blue: 0.93, alpha: 1)
    private let charcoal = CGColor(red: 0.13, green: 0.18, blue: 0.20, alpha: 1)

    init(context: CGContext, pageSize: CGSize, chinese: Bool) {
        self.context = context
        self.pageSize = pageSize
        self.chinese = chinese
    }

    func startPage() {
        if pageNumber > 0 { context.endPDFPage() }
        pageNumber += 1
        context.beginPDFPage(nil)
        context.setFillColor(warmWhite)
        context.fill(CGRect(origin: .zero, size: pageSize))
        context.setFillColor(navy)
        context.fill(CGRect(x: 0, y: pageSize.height - 24, width: pageSize.width, height: 24))
        cursorY = pageSize.height - 52
        footer()
    }

    func finish() {
        if pageNumber > 0 { context.endPDFPage() }
        context.closePDF()
    }

    func drawTitle(_ text: String) {
        draw(text, at: CGPoint(x: margin, y: cursorY), font: 22, color: navy, bold: true)
        cursorY -= 31
    }

    func drawSubtitle(_ text: String) {
        draw(text, at: CGPoint(x: margin, y: cursorY), font: 10, color: teal)
        cursorY -= 27
    }

    func drawSummary(_ entries: [Entry]) {
        let label = chinese ? "按币种小计" : "Totals by currency"
        draw(label, at: CGPoint(x: margin, y: cursorY), font: 12, color: navy, bold: true)
        cursorY -= 18
        let totals = Dictionary(grouping: entries, by: { $0.currency.uppercased() })
            .mapValues { values in values.reduce(Decimal.zero) { $0 + $1.amount } }
            .sorted { $0.key < $1.key }
        for (currency, total) in totals {
            draw("\(currency)  \(Money.number(total, currency))", at: CGPoint(x: margin, y: cursorY), font: 11, color: charcoal)
            cursorY -= 16
        }
        let count = entries.reduce(0) { $0 + $1.proofs.count }
        let caption = chinese ? "共 \(entries.count) 笔 · \(count) 份凭证"
            : "\(entries.count) \(entries.count == 1 ? "expense" : "expenses") · \(count) \(count == 1 ? "file" : "files")"
        draw(caption, at: CGPoint(x: margin, y: cursorY), font: 10, color: teal)
        cursorY -= 25
    }

    func drawTable(_ entries: [Entry]) {
        let headings = chinese ? ["日期", "商户", "类别", "币种", "金额", "凭证"] : ["Date", "Merchant", "Category", "Currency", "Amount", "Proofs"]
        let widths: [CGFloat] = [64, 170, 70, 58, 92, 42]
        drawTableHeader(headings, widths: widths)
        for entry in entries {
            if cursorY < 82 {
                startPage()
                drawTableHeader(headings, widths: widths)
            }
            let values = [date(entry.date), entry.merchant, entry.category.label(chinese), entry.currency.uppercased(), Money.number(entry.amount, entry.currency, grouped: false), String(entry.proofs.count)]
            var x = margin
            for (value, width) in zip(values, widths) {
                draw(truncate(value, to: width - 7, font: 9), at: CGPoint(x: x + 3, y: cursorY), font: 9, color: charcoal)
                x += width
            }
            context.setStrokeColor(CGColor(gray: 0.82, alpha: 1))
            context.setLineWidth(0.4)
            context.move(to: CGPoint(x: margin, y: cursorY - 5))
            context.addLine(to: CGPoint(x: pageSize.width - margin, y: cursorY - 5))
            context.strokePath()
            cursorY -= 19
        }
    }

    private var attachmentHeading = ""

    func startAttachmentSection(entry: Entry, index: Int) {
        let merchant = truncate(entry.merchant, to: 220, font: 14)
        let money = Money.number(entry.amount, entry.currency)
        attachmentHeading = "\(index). \(merchant)   ·   \(date(entry.date))   ·   \(entry.currency) \(money)"
    }

    func draw(proof: Proof) throws {
        if proof.isPDF, let document = PDFDocument(data: proof.data) {
            for pageIndex in 0..<document.pageCount {
                guard let page = document.page(at: pageIndex) else { continue }
                startPage()
                drawProofLabel("\(proof.name) · \(pageIndex + 1)/\(document.pageCount)")
                drawPDFPage(page)
            }
            return
        }
        guard let image = image(from: proof.data) else {
            startPage()
            drawProofLabel(proof.name)
            draw(chinese ? "无法预览此凭证文件。" : "This proof file could not be previewed.", at: CGPoint(x: margin, y: cursorY - 12), font: 11, color: charcoal)
            return
        }
        startPage()
        drawProofLabel(proof.name)
        drawImage(image)
    }

    private func drawTableHeader(_ labels: [String], widths: [CGFloat]) {
        context.setFillColor(navy)
        context.fill(CGRect(x: margin, y: cursorY - 5, width: pageSize.width - 2 * margin, height: 18))
        var x = margin
        for (label, width) in zip(labels, widths) {
            draw(label, at: CGPoint(x: x + 3, y: cursorY), font: 8, color: warmWhite, bold: true)
            x += width
        }
        cursorY -= 23
    }

    private func drawProofLabel(_ text: String) {
        draw(attachmentHeading, at: CGPoint(x: margin, y: cursorY), font: 13, color: navy, bold: true)
        cursorY -= 20
        let label = truncate(text, to: 390, font: 12)
        draw(chinese ? "凭证副本 · \(label)" : "Document copy · \(label)", at: CGPoint(x: margin, y: cursorY), font: 11, color: teal, bold: true)
        cursorY -= 18
    }

    private func drawImage(_ image: CGImage) {
        let available = CGRect(x: margin, y: 58, width: pageSize.width - 2 * margin, height: cursorY - 78)
        let size = CGSize(width: image.width, height: image.height)
        let scale = min(available.width / size.width, available.height / size.height, 1)
        let drawSize = CGSize(width: size.width * scale, height: size.height * scale)
        let rect = CGRect(x: available.midX - drawSize.width / 2, y: available.midY - drawSize.height / 2, width: drawSize.width, height: drawSize.height)
        context.interpolationQuality = .high
        context.draw(image, in: rect)
    }

    private func drawPDFPage(_ page: PDFPage) {
        let available = CGRect(x: margin, y: 58, width: pageSize.width - 2 * margin, height: cursorY - 78)
        let pageBounds = page.bounds(for: .mediaBox)
        guard pageBounds.width > 0, pageBounds.height > 0 else { return }
        let scale = min(available.width / pageBounds.width, available.height / pageBounds.height, 1)
        let drawSize = CGSize(width: pageBounds.width * scale, height: pageBounds.height * scale)
        let destination = CGRect(x: available.midX - drawSize.width / 2, y: available.midY - drawSize.height / 2, width: drawSize.width, height: drawSize.height)
        context.saveGState()
        context.translateBy(x: destination.minX, y: destination.minY)
        context.scaleBy(x: scale, y: scale)
        page.draw(with: .mediaBox, to: context)
        context.restoreGState()
    }

    private func footer() {
        draw(chinese ? "AutoLedger · 离线导出" : "AutoLedger · Offline export", at: CGPoint(x: margin, y: 28), font: 8, color: teal)
        let page = chinese ? "第 \(pageNumber) 页" : "Page \(pageNumber)"
        let width = textWidth(page, font: 8, bold: false)
        draw(page, at: CGPoint(x: pageSize.width - margin - width, y: 28), font: 8, color: teal)
    }

    private func date(_ value: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: value)
    }

    private func truncate(_ text: String, to width: CGFloat, font: CGFloat) -> String {
        if textWidth(text, font: font, bold: false) <= width { return text }
        var result = text
        while !result.isEmpty && textWidth(result + "…", font: font, bold: false) > width {
            result.removeLast()
        }
        return result.isEmpty ? "…" : result + "…"
    }

    private func line(_ text: String, size: CGFloat, bold: Bool, color: CGColor) -> CTLine {
        let font = CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
        let attributes = [
            NSAttributedString.Key(kCTFontAttributeName as String): font as Any,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color as Any
        ]
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    }

    private func textWidth(_ text: String, font: CGFloat, bold: Bool) -> CGFloat {
        CTLineGetTypographicBounds(line(text, size: font, bold: bold, color: navy), nil, nil, nil)
    }

    private func draw(_ text: String, at point: CGPoint, font: CGFloat, color: CGColor, bold: Bool = false) {
        context.saveGState()
        context.textMatrix = .identity
        context.textPosition = point
        CTLineDraw(line(text, size: font, bold: bold, color: color), context)
        context.restoreGState()
    }

    private func image(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 2600
        ] as CFDictionary)
    }
}
