import AppKit
import CoreText
import Foundation

// Fully fictional, offline fixtures for Rebirth01 UI and OCR tests.
// Run: swift generate_samples.swift [optional output directory]

let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ??
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().path)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

let ink = NSColor(calibratedRed: 0.055, green: 0.11, blue: 0.18, alpha: 1)
let cream = NSColor(calibratedRed: 0.975, green: 0.95, blue: 0.89, alpha: 1)
let orange = NSColor(calibratedRed: 0.82, green: 0.34, blue: 0.14, alpha: 1)
let teal = NSColor(calibratedRed: 0.12, green: 0.78, blue: 0.62, alpha: 1)
let quiet = NSColor(calibratedWhite: 0.43, alpha: 1)

func attributes(_ font: NSFont, _ color: NSColor, tracking: CGFloat = 0) -> [NSAttributedString.Key: Any] {
    var result: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
    if tracking != 0 { result[.kern] = tracking }
    return result
}

func text(_ string: String, x: CGFloat, y: CGFloat, width: CGFloat, font: NSFont, color: NSColor,
          align: NSTextAlignment = .left, tracking: CGFloat = 0) {
    let style = NSMutableParagraphStyle()
    style.alignment = align
    (string as NSString).draw(in: NSRect(x: x, y: y, width: width, height: font.pointSize * 1.55),
                              withAttributes: attributes(font, color, tracking: tracking).merging([.paragraphStyle: style]) { $1 })
}

func line(_ x: CGFloat, _ y: CGFloat, _ length: CGFloat, color: NSColor, width: CGFloat = 1) {
    color.setStroke()
    let path = NSBezierPath()
    path.lineWidth = width
    path.move(to: NSPoint(x: x, y: y))
    path.line(to: NSPoint(x: x + length, y: y))
    path.stroke()
}

func exportPNG(_ name: String, size: NSSize, draw: () -> Void) throws {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bitmapFormat: [], bytesPerRow: 0, bitsPerPixel: 0),
          let bitmapContext = NSGraphicsContext(bitmapImageRep: rep) else {
        throw NSError(domain: "fixture", code: 1)
    }
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = bitmapContext
    draw()
    NSGraphicsContext.restoreGraphicsState()
    guard let data = rep.representation(using: .png, properties: [:]) else { throw NSError(domain: "fixture", code: 1) }
    try data.write(to: output.appendingPathComponent(name))
}

func pill(_ rect: NSRect, color: NSColor) {
    color.setFill()
    NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
}

try exportPNG("payment.png", size: NSSize(width: 960, height: 1380)) {
    NSColor(calibratedRed: 0.035, green: 0.10, blue: 0.17, alpha: 1).setFill()
    NSBezierPath(rect: NSRect(x: 0, y: 0, width: 960, height: 1380)).fill()
    let white = NSColor.white
    text("Harbour House", x: 76, y: 1210, width: 808, font: .systemFont(ofSize: 48, weight: .semibold), color: white, align: .center)
    text("Payment successful", x: 76, y: 1118, width: 808, font: .systemFont(ofSize: 28, weight: .medium), color: NSColor(calibratedWhite: 0.84, alpha: 1), align: .center)
    teal.setFill(); NSBezierPath(ovalIn: NSRect(x: 415, y: 955, width: 130, height: 130)).fill()
    let check = NSBezierPath(); check.lineWidth = 14; check.lineCapStyle = .round
    check.move(to: NSPoint(x: 450, y: 1016)); check.line(to: NSPoint(x: 475, y: 988)); check.line(to: NSPoint(x: 515, y: 1042)); white.setStroke(); check.stroke()
    text("CAD 186.40", x: 60, y: 832, width: 840, font: .systemFont(ofSize: 78, weight: .bold), color: white, align: .center)
    text("2026-12-18", x: 60, y: 750, width: 840, font: .monospacedDigitSystemFont(ofSize: 28, weight: .medium), color: NSColor(calibratedWhite: 0.76, alpha: 1), align: .center)
    NSColor.white.setFill(); NSBezierPath(roundedRect: NSRect(x: 45, y: 78, width: 870, height: 530), xRadius: 32, yRadius: 32).fill()
    text("PAYMENT DETAILS", x: 100, y: 528, width: 760, font: .systemFont(ofSize: 19, weight: .bold), color: ink, tracking: 2)
    line(100, 500, 760, color: NSColor(calibratedWhite: 0.84, alpha: 1))
    text("Merchant", x: 100, y: 430, width: 350, font: .systemFont(ofSize: 25, weight: .regular), color: quiet)
    text("Harbour House", x: 450, y: 430, width: 410, font: .systemFont(ofSize: 25, weight: .semibold), color: ink, align: .right)
    text("Status", x: 100, y: 340, width: 350, font: .systemFont(ofSize: 25, weight: .regular), color: quiet)
    text("Completed", x: 450, y: 340, width: 410, font: .systemFont(ofSize: 25, weight: .semibold), color: ink, align: .right)
    text("Amount", x: 100, y: 250, width: 350, font: .systemFont(ofSize: 25, weight: .regular), color: quiet)
    text("CAD 186.40", x: 450, y: 250, width: 410, font: .monospacedDigitSystemFont(ofSize: 25, weight: .semibold), color: ink, align: .right)
    pill(NSRect(x: 390, y: 126, width: 180, height: 42), color: NSColor(calibratedRed: 0.94, green: 0.96, blue: 0.97, alpha: 1))
    text("SAMPLE", x: 390, y: 135, width: 180, font: .systemFont(ofSize: 16, weight: .bold), color: ink, align: .center, tracking: 1.5)
}

var a4 = CGRect(x: 0, y: 0, width: 595, height: 842)
let folioURL = output.appendingPathComponent("folio.pdf")
let pdf = CGContext(folioURL as CFURL, mediaBox: &a4, nil)!
pdf.beginPDFPage(nil)
let context = NSGraphicsContext(cgContext: pdf, flipped: false)
NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = context
cream.setFill(); NSBezierPath(rect: a4).fill()
let hotelNameFont = NSFont(name: "Times New Roman Bold", size: 35) ?? NSFont.systemFont(ofSize: 35, weight: .bold)
text("HARBOUR HOUSE", x: 58, y: 732, width: 479, font: hotelNameFont, color: ink, align: .center, tracking: 1.6)
text("HOTEL FOLIO", x: 58, y: 687, width: 479, font: .systemFont(ofSize: 14, weight: .bold), color: orange, align: .center, tracking: 3)
line(58, 658, 479, color: ink, width: 0.8)
text("Guest folio", x: 58, y: 615, width: 250, font: .systemFont(ofSize: 15, weight: .regular), color: quiet)
text("2026-12-18", x: 347, y: 615, width: 190, font: .monospacedDigitSystemFont(ofSize: 15, weight: .medium), color: ink, align: .right)
text("DESCRIPTION", x: 58, y: 544, width: 280, font: .systemFont(ofSize: 12, weight: .bold), color: quiet, tracking: 1.2)
text("AMOUNT", x: 350, y: 544, width: 187, font: .systemFont(ofSize: 12, weight: .bold), color: quiet, align: .right, tracking: 1.2)
line(58, 522, 479, color: NSColor(calibratedWhite: 0.68, alpha: 1), width: 0.6)
text("Room", x: 58, y: 472, width: 280, font: .systemFont(ofSize: 19, weight: .regular), color: ink)
text("CAD 160.00", x: 350, y: 472, width: 187, font: .monospacedDigitSystemFont(ofSize: 19, weight: .medium), color: ink, align: .right)
line(58, 448, 479, color: NSColor(calibratedWhite: 0.78, alpha: 1), width: 0.6)
text("Tax", x: 58, y: 398, width: 280, font: .systemFont(ofSize: 19, weight: .regular), color: ink)
text("CAD 26.40", x: 350, y: 398, width: 187, font: .monospacedDigitSystemFont(ofSize: 19, weight: .medium), color: ink, align: .right)
line(58, 366, 479, color: ink, width: 0.8)
text("Total CAD 186.40", x: 58, y: 310, width: 479, font: .systemFont(ofSize: 25, weight: .bold), color: ink, align: .right)
line(58, 282, 479, color: ink, width: 1.2)
text("Balance 0.00", x: 58, y: 225, width: 479, font: .systemFont(ofSize: 22, weight: .semibold), color: orange, align: .right)
text("SAMPLE — fictional accommodation record", x: 58, y: 84, width: 479, font: .systemFont(ofSize: 11, weight: .medium), color: quiet, align: .center, tracking: 0.5)
NSGraphicsContext.restoreGraphicsState(); pdf.endPDFPage(); pdf.closePDF()

try exportPNG("coffee.png", size: NSSize(width: 720, height: 1120)) {
    NSColor.white.setFill(); NSBezierPath(rect: NSRect(x: 0, y: 0, width: 720, height: 1120)).fill()
    let mono = NSFont.monospacedSystemFont(ofSize: 29, weight: .regular)
    let boldMono = NSFont.monospacedSystemFont(ofSize: 34, weight: .bold)
    text("Willow Cafe", x: 50, y: 1015, width: 620, font: boldMono, color: .black, align: .center)
    text("SAMPLE RECEIPT", x: 50, y: 965, width: 620, font: mono, color: .black, align: .center)
    text("2026-12-19", x: 50, y: 915, width: 620, font: mono, color: .black, align: .center)
    line(58, 875, 604, color: .black, width: 1.2)
    text("Latte                 22.00", x: 58, y: 812, width: 604, font: mono, color: .black)
    text("Butter croissant      16.50", x: 58, y: 755, width: 604, font: mono, color: .black)
    line(58, 710, 604, color: .black, width: 1.2)
    text("TOTAL CNY 38.50", x: 58, y: 640, width: 604, font: boldMono, color: .black, align: .right)
    text("CARD PAYMENT", x: 58, y: 574, width: 604, font: mono, color: .black, align: .right)
    line(58, 520, 604, color: .black, width: 1.2)
    text("Thank you", x: 58, y: 430, width: 604, font: mono, color: .black, align: .center)
    text("FICTIONAL SAMPLE", x: 58, y: 90, width: 604, font: NSFont.monospacedSystemFont(ofSize: 19, weight: .regular), color: .black, align: .center)
}

print("Wrote fixtures to \(output.path)")
