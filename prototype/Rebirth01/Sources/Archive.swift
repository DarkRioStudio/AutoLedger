import SwiftUI
import UniformTypeIdentifiers
import PDFKit

struct Details: View {
    @EnvironmentObject private var desk: Desk
    let entry: Entry
    let wide: Bool
    @State private var confirm = false

    var body: some View {
        VStack(spacing: 0) {
            HeadlineBar(title: desk.t("支出详情", "Expense details"), back: desk.t("返回", "Back"),
                        action: { desk.route = .home }) {
                Button(desk.t("编辑", "Edit")) { desk.route = .review(Draft(entry: entry)) }
                    .buttonStyle(.plain).font(.headline).foregroundStyle(Paper.green)
                    .frame(minHeight: 44).accessibilityIdentifier("edit")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(entry.merchant).font(.title2.weight(.medium))
                        PageTitle(text: "\(entry.currency) \(Money.number(entry.amount, entry.currency))")
                        Label(entry.category.label(desk.chinese) + "  ·  " + entry.date.shortDate(desk.chinese),
                              systemImage: entry.category.symbol)
                            .font(.subheadline).foregroundStyle(Paper.dim)
                    }
                    Line()
                    if entry.proofs.isEmpty {
                        Text(desk.t("手动记录，没有附加凭证。", "Manual record with no documents.")).foregroundStyle(Paper.dim)
                    } else {
                        SectionTitle(text: desk.t("原始凭证 · \(entry.proofs.count) 份", "Originals · \(entry.proofs.count)"))
                        EvidenceStrip(proofs: entry.proofs, expanded: true)
                    }
                    Button {
                        desk.route = .export(entry.id)
                    } label: {
                        Label(desk.t("只导出这一笔", "Export this expense"), systemImage: "square.and.arrow.up")
                    }.buttonStyle(ActionStyle()).accessibilityIdentifier("exportOne")
                    Button(role: .destructive) { confirm = true } label: {
                        Label(desk.t("移除这笔支出", "Remove expense"), systemImage: "trash")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(.plain).foregroundStyle(.red).accessibilityIdentifier("remove")
                }.padding(.vertical, 18)
            }
        }.padding(.horizontal, wide ? 38 : 20).frame(maxWidth: 730)
        .alert(desk.t("移除这笔支出及全部凭证？", "Remove this expense and its documents?"), isPresented: $confirm) {
            Button(desk.t("移除", "Remove"), role: .destructive) { desk.remove(entry.id) }
            Button(desk.t("取消", "Cancel"), role: .cancel) {}
        }
    }
}

struct ExportedFile: FileDocument {
    static let readableContentTypes: [UTType] = [.pdf, .commaSeparatedText]
    let data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let payload = configuration.file.regularFileContents else { throw BookError.unreadable }
        data = payload
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct ExportView: View {
    @EnvironmentObject private var desk: Desk
    let entries: [Entry]
    let wide: Bool
    let entryID: UUID?
    @State private var pdf: Data?
    @State private var pick: UTType = .pdf
    @State private var exporting = false
    @State private var file: ExportedFile?
    @State private var result: String?
    @State private var failed = false

    var body: some View {
        VStack(spacing: 10) {
            HeadlineBar(title: desk.t("导出凭证清单", "Export archive"), back: desk.t("返回", "Back"), action: {
                desk.route = entryID.map(Route.details) ?? .home
            }) {
                if let pdf {
                    let pages = PDFDocument(data: pdf)?.pageCount ?? 0
                    Text(desk.t("\(pages) 页", "\(pages) \(pages == 1 ? "page" : "pages")"))
                        .font(.subheadline).foregroundStyle(Paper.dim)
                }
            }
            if let pdf {
                PDFReader(data: pdf).clipShape(RoundedRectangle(cornerRadius: 12))
                    .accessibilityLabel(desk.t("导出预览", "Export preview"))
            } else if failed {
                ContentUnavailableView(desk.t("生成 PDF 失败", "Couldn’t create the PDF"), systemImage: "doc.badge.ellipsis",
                    description: Text(desk.t("仍可保存 CSV 明细。", "You can still save the CSV.")))
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            let proofs = entries.reduce(0) { $0 + $1.proofs.count }
            Text(result ?? desk.t("\(entries.count) 笔支出 · \(proofs) 份凭证。PDF 含凭证副本，CSV 仅含明细。",
                                 "\(entries.count) \(entries.count == 1 ? "expense" : "expenses") · \(proofs) \(proofs == 1 ? "file" : "files"). PDF includes copies. CSV includes rows only."))
                .font(.footnote).foregroundStyle(Paper.dim).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button {
                    pick = .commaSeparatedText
                    file = ExportedFile(ArchiveExport.csv(entries))
                    exporting = true
                } label: { Label("CSV", systemImage: "tablecells") }
                    .buttonStyle(ActionStyle(secondary: true)).accessibilityIdentifier("csv")
                Button {
                    guard let pdf else { return }
                    pick = .pdf
                    file = ExportedFile(pdf)
                    exporting = true
                } label: { Label(desk.t("保存 PDF", "Save PDF"), systemImage: "square.and.arrow.down") }
                    .buttonStyle(ActionStyle()).disabled(pdf == nil).accessibilityIdentifier("pdf")
            }.padding(.bottom, 13)
        }
        .padding(.horizontal, wide ? 38 : 20).frame(maxWidth: 900)
        .task {
            let zh = desk.chinese
            do {
                pdf = try await Task.detached(priority: .userInitiated) { try ArchiveExport.pdf(entries, chinese: zh) }.value
            } catch { failed = true }
        }
        .fileExporter(isPresented: $exporting, document: file, contentType: pick, defaultFilename: "AutoLedger-\(entries.count)") { outcome in
            switch outcome {
            case .success: result = desk.t("已存到所选位置", "Saved to the selected location")
            case .failure: result = desk.t("保存失败，请重新选择位置。", "Couldn’t save. Choose another location.")
            }
        }
    }
}
