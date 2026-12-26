import SwiftUI
import ImageIO
import PDFKit
#if os(iOS)
import PhotosUI
#endif

enum PreviewImage {
    private static let artwork: [String: Image] = {
        var values = [String: Image]()
        for sample in Sample.allCases {
            if let url = sample.url, let data = try? Data(contentsOf: url) {
                values[sample.rawValue] = image(data, pdf: sample == .folio, pixels: 650)
            }
        }
        return values
    }()

    static func sample(_ sample: Sample) -> Image {
        artwork[sample.rawValue] ?? Image(systemName: "doc")
    }

    static func image(_ data: Data, pdf: Bool, pixels: Int = 360) -> Image? {
        if pdf {
            guard let document = PDFDocument(data: data), let page = document.page(at: 0) else { return nil }
            let thumbnail = withExtendedLifetime(document) {
                page.thumbnail(of: CGSize(width: pixels, height: pixels), for: .mediaBox)
            }
            #if os(macOS)
            return Image(nsImage: thumbnail)
            #else
            return Image(uiImage: thumbnail)
            #endif
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels
              ] as CFDictionary) else { return nil }
        return Image(decorative: thumb, scale: 1)
    }
}

#if os(macOS)
struct PDFReader: NSViewRepresentable {
    let data: Data
    func makeNSView(context: Context) -> PDFView { makeReader(data) }
    func updateNSView(_ view: PDFView, context: Context) {}
}
#else
struct PDFReader: UIViewRepresentable {
    let data: Data
    func makeUIView(context: Context) -> PDFView { makeReader(data) }
    func updateUIView(_ view: PDFView, context: Context) {}
}
#endif

private func makeReader(_ data: Data) -> PDFView {
    let view = PDFView()
    view.displayMode = .singlePageContinuous
    view.document = PDFDocument(data: data)
    view.autoScales = true
    return view
}

struct Original: View {
    @EnvironmentObject private var desk: Desk
    @Environment(\.dismiss) private var dismiss
    let proof: Proof
    @State private var zoom = 1.0
    var body: some View {
        VStack(spacing: 0) {
            HeadlineBar(title: proof.name, back: desk.t("关闭原件", "Close original"), action: { dismiss() }) {
                if !proof.isPDF {
                    IconControl(symbol: zoom == 1 ? "plus.magnifyingglass" : "minus.magnifyingglass",
                                title: desk.t("调整缩放", "Toggle zoom")) { zoom = zoom == 1 ? 2.4 : 1 }
                }
            }.padding(.horizontal, 16)
            if proof.isPDF {
                PDFReader(data: proof.data)
            } else {
                GeometryReader { proxy in
                    ScrollView([.vertical, .horizontal]) {
                        if let image = PreviewImage.image(proof.data, pdf: false, pixels: 2600) {
                            image.resizable().scaledToFit()
                                .frame(width: proxy.size.width * zoom, height: proxy.size.height * zoom)
                                .accessibilityLabel(proof.name)
                                .onTapGesture(count: 2) { zoom = zoom == 1 ? 2.4 : 1 }
                        }
                    }
                }
            }
        }.background(Paper.background)
    }
}

struct EvidenceStrip: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var desk: Desk
    let proofs: [Proof]
    var expanded = false
    var body: some View {
        let columns = typeSize.isAccessibilitySize ? 1 : min(2, proofs.count)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: max(1, columns)), spacing: 12) {
            ForEach(proofs) { item in
                Button {
                    desk.overlay = .proof(item)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        if expanded {
                            thumbnail(item).frame(height: 185).frame(maxWidth: .infinity)
                        }
                        HStack(spacing: 8) {
                            if !expanded { thumbnail(item).frame(width: 33, height: 49) }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.label(desk.chinese)).font(.subheadline.weight(.semibold))
                                Text(item.usedTranscript ? desk.t("样例文字", "Sample text")
                                    : item.isPDF ? "PDF" : desk.t("查看原图", "View image"))
                                    .font(.caption).foregroundStyle(Paper.dim)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.left.and.arrow.down.right").font(.caption)
                                .foregroundStyle(Paper.dim).accessibilityHidden(true)
                        }
                    }
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Paper.surface, in: RoundedRectangle(cornerRadius: 13))
                    .overlay(RoundedRectangle(cornerRadius: 13).stroke(Paper.line, lineWidth: 0.7))
                }.buttonStyle(.plain)
                .accessibilityIdentifier(item.isFolio ? "folio" : "payment")
                .accessibilityHint(desk.t("查看原始凭证", "View the original document"))
            }
        }
    }

    private func thumbnail(_ proof: Proof) -> some View {
        (PreviewImage.image(proof.data, pdf: proof.isPDF, pixels: expanded ? 600 : 150) ?? Image(systemName: "doc"))
            .resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 3)).accessibilityHidden(true)
    }
}

struct ImportActions: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var desk: Desk
    #if os(iOS)
    @State private var picked: [PhotosPickerItem] = []
    #endif
    var body: some View {
        #if os(iOS)
        let photoTitle = desk.t("相册", "Photos")
        #endif
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 9)) : AnyLayout(HStackLayout(spacing: 9))
        layout {
            #if os(iOS)
            PhotosPicker(selection: $picked, maxSelectionCount: 6, matching: .images, photoLibrary: .shared()) {
                Label(photoTitle, systemImage: "photo").lineLimit(1).minimumScaleFactor(0.77)
            }
            .onChange(of: picked) { _, values in
                guard !values.isEmpty else { return }
                Task {
                    desk.busy = true
                    do {
                        var files: [Input] = []
                        var bytes = 0
                        for item in values {
                            guard let data = try await item.loadTransferable(type: Data.self) else { throw BookError.unreadable }
                            bytes += data.count
                            guard bytes <= Importer.capacity else { throw BookError.tooLarge }
                            files.append(.photo(data))
                        }
                        picked = []
                        desk.busy = false
                        desk.add(files)
                    } catch {
                        picked = []
                        desk.busy = false
                        desk.issue = desk.t("未能读取所选照片，请选取合计 32 MB 以内的本机图片。", "Choose readable photos on this device totaling up to 32 MB.")
                    }
                }
            }
            #endif
            Button { desk.chooseFile = true } label: {
                #if os(iOS)
                Label(desk.t("文件", "Files"), systemImage: "folder")
                #else
                Label(desk.t("图片或 PDF", "Images or PDF"), systemImage: "folder")
                #endif
            }.accessibilityIdentifier("files")
            Button {
                desk.route = .review(.blank)
            } label: {
                Label(desk.t("手动", "Type"), systemImage: "pencil")
            }.accessibilityIdentifier("manual")
        }.buttonStyle(ActionStyle(secondary: true))
    }
}

struct LabNotes: View {
    @EnvironmentObject private var desk: Desk
    @Environment(\.dismiss) private var dismiss
    @State private var confirm = false
    var body: some View {
        VStack(spacing: 0) {
            HeadlineBar(title: desk.t("实验设置", "Lab settings"), back: desk.t("关闭", "Close"), action: { dismiss() }) {
                Button(desk.chinese ? "English" : "简体中文") { desk.chinese.toggle() }
                    .buttonStyle(ActionStyle(secondary: true, compact: true)).accessibilityIdentifier("language")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    PageTitle(text: desk.t("数据留在哪里？", "Where is the data?"))
                    Text(desk.t("只用虚构资料试验。选中的文件和记录保存在此设备的独立实验账本中，不会同步到正式版，也不随系统备份恢复。卸载或换机前，请先保存需要的副本。", "Use fictional documents only. Selected files and records stay in this lab’s separate local ledger. No sync or backup. Export any copies you need before removing the app or changing devices."))
                    Text(desk.t("本机识别图片和 PDF 文字层。扫描版 PDF 可能需要补录。凭证上限共 32 MB，每份 PDF 限 12 页。若识别过慢或不可用，内置样例会使用标明来源的示例文字。", "On-device recognition. Up to 32 MB total, 12 pages per PDF. Scanned PDFs may need manual entry. Only bundled samples can use a labeled transcript if recognition is slow or unavailable."))
                        .font(.subheadline).foregroundStyle(Paper.dim)
                    Line()
                    SectionTitle(text: desk.t("付费概念 · 无法购买", "PRO CONCEPT · NO PURCHASE"))
                    Text(desk.t("偶尔住店，免费整理。", "Free for the occasional trip.")).font(.title2.bold())
                    Text(desk.t("单次导入、核对、保存和导出都可体验。频繁出差时，Pro 的价值在于自动收取酒店邮件、批量整理和月末复核。本实验未连接邮箱或商店。", "Try individual imports, review, saving and export here. For frequent travel, Pro could collect hotel emails, organize batches and review the month. Mail and purchases are disconnected."))
                    if !desk.book.entries.isEmpty || !desk.book.inbox.isEmpty {
                        Line()
                        Button(role: .destructive) { confirm = true } label: {
                            Label(desk.t("清空实验账本", "Clear lab ledger"), systemImage: "trash").frame(minHeight: 44)
                        }.buttonStyle(.plain).foregroundStyle(.red)
                        .accessibilityIdentifier("reset")
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 19)
            }
        }
        .padding(.horizontal, 22).background(Paper.background)
        .alert(desk.t("清空所有实验记录和凭证？", "Delete all lab records and documents?"), isPresented: $confirm) {
            Button(desk.t("清空", "Clear"), role: .destructive) { desk.clear() }
            Button(desk.t("取消", "Cancel"), role: .cancel) {}
        } message: {
            Text(desk.t("此操作无法撤销。已导出的文件不受影响。", "This cannot be undone. Existing exported files are unaffected."))
        }
    }
}
