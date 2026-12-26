import SwiftUI

struct Review: View {
    @EnvironmentObject private var desk: Desk
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var draft: Draft
    @State private var amount: String
    @State private var confirmRemoval = false
    @State private var confirmSeparate = false
    @State private var dateConfirmed: Bool
    @State private var verified = false
    @State private var attachChoice: UUID?
    @FocusState private var focused: Field?
    let wide: Bool
    private enum Field { case amount, merchant }

    init(draft: Draft, wide: Bool) {
        _draft = State(initialValue: draft)
        let entry = draft.entry
        _amount = State(initialValue: entry.amount > 0 ? Money.number(entry.amount, entry.currency, grouped: false) : "")
        _dateConfirmed = State(initialValue: !draft.dateMissing)
        self.wide = wide
    }

    private var entry: Entry {
        var updated = draft.entry
        updated.merchant = updated.merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.amount = Money.read(amount) ?? 0
        return updated
    }
    private var stored: Bool { desk.book.inbox.contains { $0.id == draft.id } }
    private var editing: Bool { desk.book.entries.contains { $0.id == draft.id } }
    private var paired: Bool { draft.originalParts.count > 1 }
    private var matches: [Entry] {
        guard !editing && dateConfirmed else { return [] }
        return desk.book.entries.filter { $0.matches(entry) }
    }
    private var match: Entry? {
        matches.count == 1 ? matches.first : matches.first { $0.id == attachChoice }
    }
    private var checkOriginal: Bool {
        stored && !draft.multiple && entry.proofs.contains { !$0.isSample || $0.usedTranscript }
    }
    private var ready: Bool { entry.isComplete && dateConfirmed && (!checkOriginal || verified) && !draft.multiple }
    private var canAttach: Bool { !matches.isEmpty && !entry.proofs.isEmpty }
    private var title: String {
        if editing { return desk.t("修改支出", "Edit expense") }
        if !stored { return desk.t("手动记一笔", "New expense") }
        return desk.t("核对支出", "Review expense")
    }
    private var confirmText: String {
        if editing { return desk.t("保存修改", "Save changes") }
        if !matches.isEmpty { return desk.t("确认是另一笔", "Confirm a separate expense") }
        return paired ? desk.t("两份凭证，记 1 笔", "Save as one expense") : desk.t("记 1 笔支出", "Save expense")
    }

    var body: some View {
        VStack(spacing: 0) {
            HeadlineBar(title: title, back: desk.t("返回", "Back"), action: back) {
                if stored {
                    Button(desk.t("稍后核对", "Later")) { back() }
                        .buttonStyle(.plain).foregroundStyle(Paper.green).font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44).accessibilityIdentifier("later")
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    if wide && !entry.proofs.isEmpty {
                        HStack(alignment: .top, spacing: 30) {
                            VStack(alignment: .leading, spacing: 16) {
                                context
                                EvidenceStrip(proofs: entry.proofs, expanded: true)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            VStack(spacing: 12) {
                                fields
                                confirmArea
                            }.frame(maxWidth: 382)
                        }
                    } else {
                        context
                        if !entry.proofs.isEmpty { EvidenceStrip(proofs: entry.proofs) }
                        fields
                    }
                    if matches.count > 1 && canAttach {
                        SectionTitle(text: desk.t("要补到哪一笔？", "Which saved expense?"))
                        ForEach(Array(matches.enumerated()), id: \.element.id) { index, saved in
                            Button {
                                attachChoice = saved.id
                            } label: {
                                HStack {
                                    Image(systemName: attachChoice == saved.id ? "checkmark.circle.fill" : "circle")
                                    Text("#\(index + 1)")
                                    EntryRow(entry: saved)
                                }
                            }.buttonStyle(.plain)
                        }
                    }
                    if stored {
                        Button {
                            confirmRemoval = true
                        } label: {
                            Label(desk.t("移出待核对", "Discard draft"), systemImage: "trash")
                                .font(.footnote).frame(minHeight: 40)
                        }.buttonStyle(.plain).foregroundStyle(Paper.dim).accessibilityIdentifier("discard")
                    }
                }.padding(.top, 8).padding(.bottom, 10).frame(maxWidth: wide && entry.proofs.isEmpty ? 540 : .infinity)
                .frame(maxWidth: .infinity)
            }.scrollBounceBehavior(.basedOnSize)
            if !wide || entry.proofs.isEmpty { confirmArea }
        }
        .padding(.horizontal, wide ? 38 : 20).frame(maxWidth: 1040)
        .alert(desk.t("移除这份草稿和所附凭证？", "Remove this draft and its files?"), isPresented: $confirmRemoval) {
            Button(desk.t("移除", "Remove"), role: .destructive) { desk.remove(draft.id) }
            Button(desk.t("取消", "Cancel"), role: .cancel) {}
        }
        .alert(desk.t("确实有两笔相同支出？", "Two separate charges?"), isPresented: $confirmSeparate) {
            Button(desk.t("另记一笔", "Add separately")) { desk.post(entry) }
            Button(desk.t("返回核对", "Review again"), role: .cancel) {}
        } message: {
            Text(desk.t("账本中已有同日、同商户、同币种和同金额的支出。继续会再计入一次。", "A matching expense is already saved for this date and merchant. Continuing counts the amount again."))
        }
        #if os(iOS)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(desk.t("完成", "Done")) { focused = nil }
            }
        }
        #endif
    }

    @ViewBuilder private var context: some View {
        if !entry.proofs.isEmpty {
            if draft.multiple {
                warning(desk.t("可能包含多笔，未取总额。请分别导入单笔截图。", "This may include multiple charges. Use one screenshot per expense."))
            } else if draft.unreadable {
                warning(desk.t("没读到文字。原件已保留，请对照补录。", "No readable text. Check the original and fill in the details."))
            } else if paired {
                VStack(alignment: .leading, spacing: 5) {
                    Label(desk.t("这两份像是同一笔", "These look like one expense"), systemImage: "link")
                        .font(.title3.weight(.semibold)).foregroundStyle(Paper.green)
                    Text(desk.t("商户、日期、币种和金额一致。轻点查看原件。", "Merchant, day, currency and total match. Tap to inspect."))
                        .font(.footnote).foregroundStyle(Paper.dim).fixedSize(horizontal: false, vertical: true)
                }
            } else if !editing {
                Text(desk.t("对照原件确认金额和日期。", "Check the amount and date against the original."))
                    .font(.subheadline).foregroundStyle(Paper.dim)
            }
            if entry.proofs.contains(where: \.usedTranscript) {
                warning(desk.t("图片识别较慢或不可用，已改用样例文字。", "Image recognition slow or unavailable. Using the sample transcript."))
            }
        }
    }

    private func warning(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.circle").font(.subheadline)
            .foregroundStyle(Paper.rust).fixedSize(horizontal: false, vertical: true)
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 6) {
                Picker(desk.t("币种", "Currency"), selection: $draft.entry.currency) {
                    Text(desk.t("币种", "Code")).tag("")
                    ForEach(Money.common, id: \.self) { code in Text(code).tag(code) }
                    if !entry.currency.isEmpty && !Money.common.contains(entry.currency) {
                        Text(entry.currency).tag(entry.currency)
                    }
                }
                .labelsHidden().pickerStyle(.menu).fixedSize().controlSize(.large)
                .accessibilityIdentifier("currency")
                TextField("0.00", text: $amount)
                    .textFieldStyle(.plain).font(.system(size: 35, weight: .semibold, design: .rounded))
                    .monospacedDigit().multilineTextAlignment(.trailing)
                    .frame(minHeight: 52).focused($focused, equals: .amount)
                    .accessibilityLabel(desk.t("支出金额", "Amount")).accessibilityIdentifier("amount")
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .onSubmit { focused = .merchant }
            }
            if !amount.isEmpty && (entry.amount <= 0 || !Money.validScale(entry.amount, entry.currency)) {
                warning(desk.t("请填写有效正数，小数最多 \(Money.digits(entry.currency)) 位。", "Enter a positive amount with up to \(Money.digits(entry.currency)) decimal places."))
            }
            if entry.currency.isEmpty { warning(desk.t("币种不明确，请选择。", "Choose the original currency.")) }
            Line()
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout())
            layout {
                SectionTitle(text: desk.t("商户", "Merchant"))
                TextField(desk.t("输入商户名称", "Enter merchant"), text: $draft.entry.merchant)
                    .textFieldStyle(.plain).font(.body.weight(.medium)).multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                    .focused($focused, equals: .merchant).accessibilityIdentifier("merchant")
                    .onSubmit { focused = nil }
            }.frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
            Line()
            HStack {
                SectionTitle(text: desk.t("日期", "Date"))
                Spacer()
                DatePicker(desk.t("交易日期", "Transaction day"), selection: $draft.entry.date, displayedComponents: .date)
                    .labelsHidden().datePickerStyle(.compact).accessibilityIdentifier("date")
                    .onChange(of: draft.entry.date) { _, _ in dateConfirmed = true }
            }.frame(minHeight: 38)
            if draft.dateMissing && !checkOriginal {
                CheckLine(title: desk.t("未识别日期，确认所选日期", "Date missing. Confirm selected day"), value: $dateConfirmed)
                    .accessibilityIdentifier("checkDate")
            }
            Line()
            HStack {
                SectionTitle(text: desk.t("分类", "Category"))
                Spacer()
                Picker(desk.t("分类", "Category"), selection: $draft.entry.category) {
                    ForEach(Category.allCases, id: \.self) { kind in
                        Label(kind.label(desk.chinese), systemImage: kind.symbol).tag(kind)
                    }
                }.labelsHidden().pickerStyle(.menu).fixedSize().accessibilityIdentifier("category")
            }.frame(minHeight: 38)
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
        .background(Paper.surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Paper.line, lineWidth: 0.7))
    }

    private var confirmArea: some View {
        VStack(spacing: 7) {
            if checkOriginal {
                if draft.dateMissing && !dateConfirmed {
                    warning(desk.t("日期未识别，暂填今天。请核实。", "Missing date. Check today’s placeholder."))
                }
                CheckLine(title: desk.t("已对照原件核实金额和日期", "I checked the amount and date"), value: $verified)
                    .onChange(of: verified) { _, checked in if checked { dateConfirmed = true } }
                    .accessibilityIdentifier("verified")
            }
            if !matches.isEmpty {
                warning(desk.t("已有同日、同商户、同币种和同金额的支出。", "Another expense matches this day, merchant and total."))
            }
            if canAttach {
                HStack(spacing: 10) {
                    Button(desk.t("只补凭证", "Attach only")) {
                        if let match { desk.post(entry, to: match.id) }
                    }.disabled(!ready || match == nil).accessibilityIdentifier("attach")
                    Button(desk.t("另记一笔", "Add separately")) {
                        confirmSeparate = true
                    }.disabled(!ready).accessibilityIdentifier("separate")
                }.buttonStyle(ActionStyle(secondary: true))
            } else {
                Button {
                    focused = nil
                    if !matches.isEmpty { confirmSeparate = true }
                    else { desk.post(entry) }
                } label: {
                    Label(confirmText, systemImage: "checkmark")
                }
                .buttonStyle(ActionStyle()).accessibilityIdentifier("save")
                .disabled(!ready)
            }
            if paired {
                Button {
                    desk.split(draft)
                } label: {
                    Text(desk.t("拆开核对", "Review separately")).frame(minWidth: 130, minHeight: 44)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(Paper.green).font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("split")
            }
        }.padding(.top, 9).padding(.bottom, 8).frame(maxWidth: 540)
        .onChange(of: amount) { _, _ in verified = false }
        .onChange(of: draft.entry.date) { _, _ in verified = false }
        .onChange(of: draft.entry.currency) { _, _ in verified = false }
    }

    private func back() {
        if editing { desk.route = .details(draft.id) }
        else if stored {
            var pending = draft
            pending.entry = entry
            pending.dateMissing = !dateConfirmed
            desk.later(pending)
        } else { desk.route = .home }
    }
}


private struct CheckLine: View {
    @EnvironmentObject private var desk: Desk
    let title: String
    @Binding var value: Bool
    var body: some View {
        Button { value.toggle() } label: {
            HStack(spacing: 10) {
                Image(systemName: value ? "checkmark.square.fill" : "square")
                    .font(.title2).foregroundStyle(Paper.green)
                Text(title).font(.subheadline.weight(.medium)).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }.frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title)
            .accessibilityValue(value ? desk.t("已核实", "Checked") : desk.t("未核实", "Not checked"))
            .accessibilityAddTraits(value ? .isSelected : [])
    }
}
