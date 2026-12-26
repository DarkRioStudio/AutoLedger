import SwiftUI

private extension Color {
    static func pair(_ day: UInt32, _ night: UInt32) -> Color {
        #if os(macOS)
        return Color(nsColor: NSColor(name: nil) { mode in
            let hex = mode.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? night : day
            return NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
        #else
        return Color(uiColor: UIColor { mode in
            let hex = mode.userInterfaceStyle == .dark ? night : day
            return UIColor(red: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
        #endif
    }
}

enum Paper {
    static let background = Color.pair(0xF8F8F3, 0x101A19)
    static let surface = Color.pair(0xFFFFFF, 0x1B2A28)
    static let ink = Color.pair(0x122C2B, 0xE9F0EB)
    static let dim = Color.pair(0x566663, 0xADC0BB)
    static let line = Color.pair(0xD5DEDA, 0x354744)
    static let green = Color.pair(0x006557, 0x7AD9C0)
    static let buttonInk = Color.pair(0xFFFFFF, 0x073530)
    static let mist = Color.pair(0xE1EFE9, 0x1D3933)
    static let rust = Color.pair(0x9C461A, 0xFFB789)
    static let apricot = Color(red: 1, green: 0.68, blue: 0.32)
}

extension Category {
    func label(_ zh: Bool) -> String {
        switch self {
        case .hotel: return zh ? "住宿" : "Stay"
        case .food: return zh ? "餐饮" : "Dining"
        case .transport: return zh ? "交通" : "Travel"
        case .shopping: return zh ? "购物" : "Shopping"
        case .other: return zh ? "其他" : "Other"
        }
    }
    var symbol: String {
        switch self {
        case .hotel: return "bed.double"
        case .food: return "fork.knife"
        case .transport: return "tram"
        case .shopping: return "bag"
        case .other: return "receipt"
        }
    }
}

extension Proof {
    func label(_ zh: Bool) -> String {
        if isFolio { return zh ? "酒店水单" : "Hotel folio" }
        if isPDF { return zh ? "PDF 文档" : "PDF" }
        if isSample && name == "payment.png" { return zh ? "支付截图" : "Payment" }
        return zh ? "图片凭证" : "Image"
    }
}

extension Date {
    func shortDate(_ zh: Bool) -> String {
        formatted(.dateTime.year().month(.abbreviated).day().locale(Locale(identifier: zh ? "zh_CN" : "en_US")))
    }
}

struct ActionStyle: ButtonStyle {
    var secondary = false
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        Content(secondary: secondary, compact: compact, configuration: configuration)
    }
    private struct Content: View {
        let secondary: Bool
        let compact: Bool
        let configuration: Configuration
        @Environment(\.isEnabled) var enabled
        @Environment(\.accessibilityReduceMotion) var reduce
        var body: some View {
            configuration.label
                .font(.system(.body, design: .default, weight: .semibold))
                .multilineTextAlignment(.center)
                .padding(.horizontal, secondary && !compact ? 8 : 15).padding(.vertical, 8)
                .frame(maxWidth: compact ? nil : .infinity, minHeight: compact ? 44 : 52)
                .foregroundStyle(secondary ? Paper.green : Paper.buttonInk)
                .background(secondary ? Paper.mist : Paper.green, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .contentShape(Rectangle())
                .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.78 : 1)
                .scaleEffect(configuration.isPressed && !reduce ? 0.985 : 1)
        }
    }
}

struct IconControl: View {
    let symbol: String
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Paper.ink).frame(width: 44, height: 44)
                .background(Paper.surface, in: Circle())
                .overlay(Circle().stroke(Paper.line, lineWidth: 0.7))
        }.buttonStyle(.plain).accessibilityLabel(title).help(title)
    }
}

struct HeadlineBar<Trailing: View>: View {
    var title: String
    var back: String
    let action: () -> Void
    @ViewBuilder var trailing: () -> Trailing
    var body: some View {
        HStack(spacing: 10) {
            IconControl(symbol: "chevron.backward", title: back, action: action).accessibilityIdentifier("back")
            Text(title).font(.headline).lineLimit(2)
            Spacer(minLength: 0)
            trailing()
        }.padding(.vertical, 8)
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(Paper.dim)
    }
}

struct PageTitle: View {
    let text: String
    var body: some View {
        Text(text).font(.system(.largeTitle, design: .rounded, weight: .bold))
            .tracking(-0.7).fixedSize(horizontal: false, vertical: true)
    }
}

struct Line: View {
    var body: some View { Rectangle().fill(Paper.line).frame(height: 1) }
}

struct TicketStack: View {
    var body: some View {
        GeometryReader { proxy in
            let h = min(proxy.size.height, proxy.size.width / 1.4)
            let width = h * 0.53
            ZStack {
                Ellipse().stroke(Paper.line, style: StrokeStyle(lineWidth: 1.4, dash: [4, 5]))
                    .frame(width: h * 1.4, height: h * 0.61).rotationEffect(.degrees(-16))
                Circle().fill(Paper.mist).frame(width: h * 1.08).offset(y: -h * 0.01)
                PreviewImage.sample(.payment)
                    .resizable().scaledToFit().frame(width: width)
                    .clipShape(RoundedRectangle(cornerRadius: h * 0.042))
                    .shadow(color: .black.opacity(0.14), radius: 9, x: 0, y: 6)
                    .rotationEffect(.degrees(-12)).offset(x: -h * 0.225, y: -h * 0.04)
                PreviewImage.sample(.folio)
                    .resizable().scaledToFit().frame(width: width * 1.03)
                    .clipShape(RoundedRectangle(cornerRadius: h * 0.015))
                    .overlay(RoundedRectangle(cornerRadius: h * 0.015).stroke(.black.opacity(0.06)))
                    .shadow(color: .black.opacity(0.16), radius: 9, x: 0, y: 7)
                    .rotationEffect(.degrees(10)).offset(x: h * 0.22, y: h * 0.045)
                Image(systemName: "checkmark")
                    .font(.system(size: h * 0.085, weight: .heavy)).foregroundStyle(Color(red: 0, green: 0.22, blue: 0.19))
                    .frame(width: h * 0.18, height: h * 0.18)
                    .background(Paper.apricot, in: Circle())
                    .overlay(Circle().stroke(Paper.background, lineWidth: h * 0.012))
                    .offset(x: h * 0.43, y: h * 0.29)
            }.frame(width: proxy.size.width, height: proxy.size.height)
        }.accessibilityHidden(true)
    }
}
