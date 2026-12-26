import SwiftUI

struct Home: View {
    @EnvironmentObject private var desk: Desk
    @Environment(\.dynamicTypeSize) private var typeSize
    let wide: Bool
    private var empty: Bool { desk.book.entries.isEmpty && desk.book.inbox.isEmpty }
    private var hasHotel: Bool { includes("payment.png") && includes("folio.pdf") }
    private func includes(_ name: String) -> Bool {
        (desk.book.entries.flatMap(\.proofs) + desk.book.inbox.flatMap(\.entry.proofs))
            .contains { $0.isSample && $0.name == name }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if empty {
                GeometryReader { proxy in
                    ScrollView {
                        if wide && !typeSize.isAccessibilitySize {
                            HStack(spacing: 12) {
                                introduction
                                    .frame(maxWidth: 375, alignment: .leading)
                                TicketStack().frame(maxWidth: .infinity, minHeight: 275, maxHeight: 350)
                            }.frame(minHeight: max(350, proxy.size.height - 26))
                        } else {
                            VStack(spacing: 16) {
                                TicketStack().frame(height: max(132, min(proxy.size.height * 0.35, 232)))
                                introduction
                            }
                            .frame(maxWidth: 440)
                            .frame(maxWidth: .infinity, minHeight: max(0, proxy.size.height - 20))
                        }
                    }.scrollBounceBehavior(.basedOnSize)
                }
            } else {
                journal
            }
        }.padding(.horizontal, wide ? 38 : 20)
            .frame(maxWidth: 1060).frame(maxWidth: .infinity)
    }

    private var header: some View {
        HStack(spacing: 9) {
            Image(systemName: "doc.on.doc.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Paper.green).accessibilityHidden(true)
            Text("AutoLedger").font(.system(size: 22, weight: .bold, design: .rounded)).tracking(-0.8)
            Text("LAB").font(.system(size: 10, weight: .bold, design: .monospaced))
                .tracking(1.1).padding(.vertical, 4).padding(.horizontal, 6).foregroundStyle(Paper.green)
                .background(Paper.mist, in: RoundedRectangle(cornerRadius: 5))
            Spacer(minLength: 2)
            if !desk.book.entries.isEmpty {
                IconControl(symbol: "square.and.arrow.up", title: desk.t("导出全部", "Export all")) {
                    desk.route = .export(nil)
                }.accessibilityIdentifier("export")
            }
            IconControl(symbol: "ellipsis", title: desk.t("隐私、语言和实验设置", "Privacy, language and lab settings")) {
                desk.overlay = .lab
            }.accessibilityIdentifier("settings")
        }.padding(.vertical, 9)
    }

    private var introduction: some View {
        VStack(alignment: wide ? .leading : .center, spacing: wide ? 22 : 14) {
            VStack(alignment: wide ? .leading : .center, spacing: 10) {
                Text(desk.t("两张凭证，只记一笔", "Two receipts.\nOne expense."))
                    .font(wide ? .system(size: 36, weight: .bold, design: .rounded) : .system(.largeTitle, design: .rounded, weight: .bold))
                    .tracking(-0.9).lineSpacing(1).minimumScaleFactor(0.85)

                Text(desk.t("一起选中支付截图和酒店水单。\n核对后，金额只算一次，原件都留着。",
                            "Add a payment screenshot and hotel folio together. Check the total once and keep both originals."))
                    .font(.body).foregroundStyle(Paper.dim).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }.multilineTextAlignment(wide ? .leading : .center)
            VStack(spacing: 10) {
                Button {
                    desk.add([.sample(.payment), .sample(.folio)])
                } label: {
                    HStack(spacing: 10) {
                        Text(desk.t("用两张样例试一试", "Try the sample pair"))
                        Image(systemName: "arrow.right").font(.subheadline.weight(.bold))
                    }
                }.buttonStyle(ActionStyle()).accessibilityIdentifier("demo")
                ImportActions()
            }
            Label(desk.t("仅用模拟资料 · 本机保存，不备份", "Samples only · Local storage, no backup"), systemImage: "lock")
                .font(.footnote).foregroundStyle(Paper.dim)
        }
    }

    private var journal: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: wide ? 22 : 16) {
                if let notice = desk.notice {
                    HStack(spacing: 9) {
                        Image(systemName: "checkmark.circle.fill").accessibilityHidden(true)
                        Text(notice).font(.subheadline.weight(.medium))
                        Spacer()
                        if desk.previous != nil {
                            Button(desk.t("撤销", "Undo")) { desk.undo() }
                                .buttonStyle(.plain).font(.subheadline.bold()).frame(minHeight: 44)
                                .accessibilityIdentifier("undo")
                        }
                    }.foregroundStyle(Paper.green).padding(.horizontal, 15).frame(minHeight: 46)
                        .background(Paper.mist, in: RoundedRectangle(cornerRadius: 13))
                }
                if wide && !typeSize.isAccessibilitySize {
                    HStack(alignment: .top, spacing: 42) {
                        VStack(alignment: .leading, spacing: 22) {
                            totals
                            controls
                        }.frame(maxWidth: 357)
                        VStack(alignment: .leading, spacing: 20) {
                            rows
                            if desk.book.entries.count == 1, let only = desk.book.entries.first, !only.proofs.isEmpty {
                                EvidenceStrip(proofs: only.proofs, expanded: true)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    totals
                    rows
                    controls
                }
            }.padding(.top, 10).padding(.bottom, 26)
        }.scrollBounceBehavior(.basedOnSize)
    }

    private var totals: some View {
        VStack(alignment: .leading, spacing: 9) {
            let list = desk.book.entries
            if list.isEmpty {
                PageTitle(text: desk.t("还没入账", "Nothing posted yet"))
                Text(desk.t("核对后再决定要不要计入支出。", "Review the evidence before counting an expense."))
                    .foregroundStyle(Paper.dim)
            } else {
                let count = list.reduce(0) { $0 + $1.proofs.count }
                SectionTitle(text: desk.t("已记支出  ·  \(list.count) 笔  /  \(count) 份凭证", "Expenses  ·  \(list.count) saved  /  \(count) \(count == 1 ? "file" : "files")"))
                ForEach(Entry.totals(list), id: \.currency) { total in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(total.currency).font(.headline).foregroundStyle(Paper.green)
                        Text(Money.number(total.amount, total.currency))
                            .font(.system(size: wide ? 48 : 40, weight: .semibold, design: .rounded))
                            .monospacedDigit().tracking(-1.2).lineLimit(1).minimumScaleFactor(0.5)
                    }.accessibilityElement(children: .combine)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var controls: some View {
        VStack(spacing: 9) {
            if !desk.book.entries.isEmpty {
                Button { desk.route = .export(nil) } label: {
                    Label(desk.t("导出凭证清单", "Export expense archive"), systemImage: "doc.richtext")
                }.buttonStyle(ActionStyle()).accessibilityIdentifier("exportArchive")
            }
            ImportActions()
            if !hasHotel || !includes("coffee.png") {
                Button {
                    if hasHotel { desk.add([.sample(.coffee)]) }
                    else { desk.add([.sample(.payment), .sample(.folio)]) }
                } label: {
                    Label(hasHotel ? desk.t("再试一张咖啡小票", "Try the café receipt") : desk.t("试用酒店样例", "Try hotel documents"),
                          systemImage: "text.viewfinder").frame(minHeight: 44)
                }.buttonStyle(.plain).font(.subheadline.weight(.semibold)).foregroundStyle(Paper.green)
                    .accessibilityIdentifier("another")
            }
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !desk.book.inbox.isEmpty {
                SectionTitle(text: desk.t("待核对 · 未计入支出", "To review · Excluded from totals"))
                ForEach(desk.book.inbox) { draft in
                    Button { desk.route = .review(draft) } label: {
                        EntryRow(entry: draft.entry, pending: true)
                    }.buttonStyle(.plain).accessibilityIdentifier("pending")
                }
            }
            if !desk.book.entries.isEmpty {
                Line()
                SectionTitle(text: desk.t("已入账", "In the ledger"))
                ForEach(desk.book.entries) { entry in
                    Button { desk.route = .details(entry.id) } label: {
                        EntryRow(entry: entry)
                    }.buttonStyle(.plain).accessibilityIdentifier("entry")
                }
            }
        }
    }
}

struct EntryRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var desk: Desk
    let entry: Entry
    var pending = false

    @ViewBuilder var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 6) {
                Text(entry.merchant.isEmpty ? desk.t("商户待确认", "Check merchant") : entry.merchant).font(.headline)
                if entry.amount > 0 {
                    Text("\(entry.currency) \(Money.number(entry.amount, entry.currency))").monospacedDigit().foregroundStyle(Paper.green)
                }
                Text(entry.date.shortDate(desk.chinese) + desk.t(" · \(entry.proofs.count) 份凭证", " · \(entry.proofs.count) \(entry.proofs.count == 1 ? "file" : "files")"))
                    .font(.caption).foregroundStyle(Paper.dim)
                Line()
            }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle()).accessibilityElement(children: .combine)
        } else {
            standardRow
        }
    }

    private var standardRow: some View {
        HStack(spacing: 11) {
            Image(systemName: pending ? "clock" : entry.category.symbol)
                .foregroundStyle(pending ? Paper.rust : Paper.green)
                .frame(width: 43, height: 43).background(Paper.mist, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.merchant.isEmpty ? desk.t("商户待确认", "Check merchant") : entry.merchant)
                    .font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                Text("\(entry.date.shortDate(desk.chinese))  ·  " + desk.t("\(entry.proofs.count) 份凭证", "\(entry.proofs.count) \(entry.proofs.count == 1 ? "file" : "files")"))
                    .font(.caption).foregroundStyle(Paper.dim)
            }
            Spacer(minLength: 1)
            if entry.amount > 0 {
                VStack(alignment: .trailing, spacing: 3) {
                    Text(Money.number(entry.amount, entry.currency))
                        .font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                    Text(entry.currency).font(.caption).foregroundStyle(Paper.dim)
                }
            }
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Paper.dim)
        }.frame(minHeight: 56).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}
