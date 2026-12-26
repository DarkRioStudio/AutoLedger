import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import PhotosUI
#endif

@main
struct RebirthApp: App {
    @StateObject private var desk = Desk()
    var body: some Scene {
        WindowGroup {
            Workbench()
                .environmentObject(desk)
                .environment(\.locale, desk.locale)
                #if os(macOS)
                .frame(minWidth: 628, minHeight: 590)
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 920, height: 710)
        .windowStyle(.hiddenTitleBar)
        .commands { CommandGroup(replacing: .newItem) {} }
        #endif
    }
}

enum Route: Equatable {
    case home, review(Draft), details(UUID), export(UUID?)
}

enum Overlay: Identifiable {
    case lab, proof(Proof)
    var id: String {
        switch self {
        case .lab: return "lab"
        case let .proof(proof): return proof.id.uuidString
        }
    }
}

@MainActor final class Desk: ObservableObject {
    @Published private(set) var book = Book()
    @Published var route = Route.home
    @Published var overlay: Overlay?
    @Published var chooseFile = false
    @Published var busy = false
    @Published private(set) var reading: Task<[Draft], Error>?
    @Published var notice: String?
    @Published var issue: String?
    @Published private(set) var previous: Book?
    @Published var chinese: Bool {
        didSet { UserDefaults.standard.set(chinese, forKey: "labChinese") }
    }

    private let storage: LocalStorage
    private(set) var loadFailed = false
    var locale: Locale { Locale(identifier: chinese ? "zh_Hans_CN" : "en_US") }
    func t(_ cn: String, _ en: String) -> String { chinese ? cn : en }

    init(storage: LocalStorage = .application) {
        self.storage = storage
        chinese = UserDefaults.standard.object(forKey: "labChinese") as? Bool ??
            (Locale.preferredLanguages.first?.hasPrefix("zh") == true)
        do { book = try storage.load() }
        catch {
            loadFailed = true
            issue = t("没有读到实验账本。已保留原文件，暂时无法写入。", "The lab file couldn’t be read. The original is intact and writes are paused.")
        }
    }

    @discardableResult private func commit(_ updated: Book, canUndo: Bool = false) -> Bool {
        do {
            guard !loadFailed else { throw BookError.unreadable }
            try storage.save(updated)
            previous = canUndo ? book : nil
            book = updated
            notice = nil
            return true
        } catch {
            issue = (error as? BookError) == .tooLarge
                ? t("实验账本最多存 32 MB 的凭证。请先导出并移除不用的记录。", "The lab holds up to 32 MB of evidence. Export and remove older records first.")
                : t("未能写入。原账本没有改变，请检查本机空间或文件权限。", "Couldn’t save. The original is unchanged. Check device storage and file access.")
            return false
        }
    }

    func stopReading() {
        reading?.cancel()
        reading = nil
        busy = false
    }

    func add(_ sources: [Input], useSampleText: Bool = false) {
        guard !busy && !sources.isEmpty else { return }
        busy = true
        let work = Task.detached(priority: .userInitiated) {
            try Importer.read(sources, useSampleText: useSampleText)
        }
        reading = work
        // Vision can spend a long time preparing its models on the first launch.
        // Only built-in practice artwork has a transcript. External input never does.
        if !useSampleText && sources.allSatisfy(\.isSample) {
            Task {
                try? await Task.sleep(for: .seconds(4))
                guard reading == work else { return }
                stopReading()
                add(sources, useSampleText: true)
            }
        }
        Task {
            let result = await work.result
            guard reading == work else { return }
            defer { reading = nil; busy = false }
            do {
                let drafts = try result.get()
                var next = book
                let skipped = next.stage(drafts)
                if skipped == drafts.count {
                    let proofs = drafts.flatMap(\.entry.proofs)
                    if let pending = book.inbox.first(where: { draft in
                        draft.entry.proofs.contains { item in proofs.contains { $0.data == item.data } }
                    }) {
                        route = .review(pending)
                    } else {
                        issue = t("这些凭证已在账本里，没有重复入账。", "These files are already in the ledger. Nothing was added.")
                    }
                    return
                }
                if commit(next), let first = next.inbox.first {
                    route = .review(first)
                    if skipped > 0 {
                        issue = t("已跳过 \(skipped) 份相同文件。其余凭证可继续核对。", "Skipped \(skipped) identical file(s). Review the new items.")
                    }
                }
            } catch {
                issue = (error as? BookError) == .tooLarge
                    ? t("请每次选择 32 MB 以内的文件，每份 PDF 不超过 12 页。", "Choose up to 32 MB at once, with at most 12 pages per PDF.")
                    : t("无法打开所选文件。这批没有导入，请改用未加密的 PDF 或清晰图片。", "Nothing was imported. Try an unlocked PDF or a readable image.")
            }
        }
    }

    func post(_ item: Entry, to match: UUID? = nil) {
        var next = book
        let editing = next.entries.contains { $0.id == item.id }
        do {
            try next.post(item, attachingTo: match)
            if commit(next, canUndo: true) {
                notice = match != nil ? t("已补上凭证，金额未变", "Evidence attached. Total unchanged.")
                    : editing ? t("已更新这笔支出", "Expense updated")
                    : t("已记 1 笔支出", "Saved one expense")
                route = .home
            }
        } catch { issue = t("请再核对商户、日期、金额和币种。", "Check the merchant, date, amount and currency.") }
    }

    func split(_ draft: Draft) {
        var next = book
        next.split(draft)
        if commit(next), let first = next.inbox.first(where: { $0.id == draft.id }) {
            route = .review(first)
        }
    }

    func later(_ draft: Draft) {
        var next = book
        if let i = next.inbox.firstIndex(where: { $0.id == draft.id }) {
            next.inbox[i] = draft
            guard commit(next) else { return }
            notice = t("留在待核对，未计入支出", "Kept for review. Excluded from totals.")
        }
        route = .home
    }

    func remove(_ id: UUID) {
        var next = book
        next.entries.removeAll { $0.id == id }
        next.inbox.removeAll { $0.id == id }
        if commit(next, canUndo: true) {
            notice = t("已移除", "Removed")
            route = .home
        }
    }

    func undo() {
        if let previous, commit(previous) {
            notice = t("已撤销", "Undone")
            route = .home
        }
    }

    func clear() {
        if commit(Book()) {
            route = .home
            overlay = nil
        }
    }
}

struct Workbench: View {
    @EnvironmentObject private var desk: Desk
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 735
            ZStack {
                Paper.background.ignoresSafeArea()
                if desk.loadFailed {
                    ContentUnavailableView(desk.t("无法读取实验账本", "Couldn’t open the lab ledger"), systemImage: "doc.badge.ellipsis",
                        description: Text(desk.t("原文件已保留，未写入任何内容。", "Your original file has been preserved.")))
                } else {
                    switch desk.route {
                    case .home:
                        Home(wide: wide)
                    case let .review(draft):
                        Review(draft: draft, wide: wide).id("\(draft.id)-\(draft.entry.proofs.count)")
                    case let .details(id):
                        if let entry = desk.book.entries.first(where: { $0.id == id }) {
                            Details(entry: entry, wide: wide)
                        }
                    case let .export(id):
                        ExportView(entries: desk.book.entries.filter { id == nil || id == $0.id }, wide: wide, entryID: id)
                    }
                }
                if desk.busy {
                    Paper.background.opacity(0.94).ignoresSafeArea()
                    VStack(spacing: 18) {
                        ProgressView().controlSize(.large)
                        Text(desk.t("正在本机读取凭证…", "Reading documents on this device…")).font(.headline)
                        if desk.reading != nil {
                            Button(desk.t("取消读取", "Cancel import")) { desk.stopReading() }
                                .buttonStyle(ActionStyle(secondary: true, compact: true))
                        }
                    }
                }
            }
            .animation(reduce ? nil : .easeOut(duration: 0.18), value: desk.route)
            .foregroundStyle(Paper.ink).tint(Paper.green)
            #if os(macOS)
            .padding(.top, 14)
            #else
            .scrollDismissesKeyboard(.interactively)
            #endif
        }
        .background(Paper.background.ignoresSafeArea())
        .sheet(item: $desk.overlay) { overlay in
            Group {
                switch overlay {
                case .lab: LabNotes()
                case let .proof(proof): Original(proof: proof)
                }
            }
            .environmentObject(desk)
            .foregroundStyle(Paper.ink).tint(Paper.green)
            #if os(macOS)
            .frame(minWidth: 530, minHeight: 590)
            #endif
        }
        .fileImporter(isPresented: $desk.chooseFile, allowedContentTypes: [.image, .pdf], allowsMultipleSelection: true) { result in
            switch result {
            case let .success(urls): desk.add(urls.map(Input.file))
            case .failure: desk.issue = desk.t("未读到文件，请重新选择。", "Unable to open the selection. Please try again.")
            }
        }
        .alert(desk.t("导入与保存", "Import & save"), isPresented: Binding(get: { desk.issue != nil }, set: { if !$0 { desk.issue = nil } })) {
            Button(desk.t("好", "OK")) { desk.issue = nil }
        } message: { Text(desk.issue ?? "") }
    }
}
