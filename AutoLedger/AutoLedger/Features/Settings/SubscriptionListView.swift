import AutoLedgerCore
import PhotosUI
import SwiftUI

struct SubscriptionListView: View {
    @EnvironmentObject private var store: LedgerStore
    @EnvironmentObject private var navigationState: AutoLedgerNavigationState
    @ObservedObject private var proEntitlement = ProEntitlementManager.shared

    @State private var selectedPhoto: PhotosPickerItem?
    @State private var isPresentingPhotoPicker = false
    @State private var isImporting = false
    @State private var isPresentingProSheet = false
    @State private var annualPriceOverrides: [String: Double] = [:]
    @State private var subscriptionNotes: [String: String] = [:]
    private let ocrService = OCRService()
    private let annualPriceKey = "subscriptionAnnualPriceOverrides"
    private let subscriptionNotesKey = "subscriptionNotes"

    var body: some View {
        NavigationSplitView {
            subscriptionList
        } detail: {
            subscriptionDetail
        }
        .navigationSplitViewStyle(.balanced)
        .autoLedgerNavigationBarChrome()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                subscriptionToolbarMenu
            }
        }
        .photosPicker(
            isPresented: $isPresentingPhotoPicker,
            selection: $selectedPhoto,
            matching: .images,
            preferredItemEncoding: .automatic
        )
        .sheet(item: $navigationState.subscriptionEditor) { presentation in
            let editableSubscription = presentation.isNew
                ? presentation.subscription.updated(currencyCode: store.ledgerCurrencyCode(for: store.targetLedgerIDForNewTransactions))
                : presentation.subscription
            SubscriptionEditView(
                subscription: editableSubscription,
                mode: presentation.mode,
                annualPrice: annualPriceOverrides[editableSubscription.id.uuidString],
                note: subscriptionNotes[editableSubscription.id.uuidString] ?? ""
            ) { updated, annualPrice, note in
                if presentation.isNew {
                    store.createSubscription(updated)
                    navigationState.selectedSubscriptionID = updated.id
                } else {
                    store.updateSubscription(updated)
                }
                saveAnnualPrice(annualPrice, for: updated)
                saveNote(note, for: updated)
                store.requestAutomaticBackup()
            }
        }
        .sheet(isPresented: $isPresentingProSheet) {
            NavigationStack {
                AutoLedgerProView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("common.close") {
                                isPresentingProSheet = false
                            }
                        }
                    }
            }
        }
        .onAppear {
            loadSupplementalSubscriptionData()
        }
        .onChange(of: scopedSubscriptions.map(\.id)) { _, visibleIDs in
            guard let selectedSubscriptionID = navigationState.selectedSubscriptionID,
                  !visibleIDs.contains(selectedSubscriptionID) else { return }
            navigationState.selectedSubscriptionID = nil
        }
        .task(id: selectedPhoto) {
            guard let item = selectedPhoto else { return }
            await importPickedPhoto(item)
        }
        .task {
            await proEntitlement.loadProducts()
            await proEntitlement.refreshEntitlements()
        }
    }

    // MARK: - Upcoming

    private var scopedSubscriptions: [Subscription] {
        store.visibleSubscriptions
    }

    private var selectedSubscription: Subscription? {
        guard let selectedSubscriptionID = navigationState.selectedSubscriptionID else { return nil }
        return scopedSubscriptions.first { $0.id == selectedSubscriptionID }
    }

    private var subscriptionToolbarMenu: some View {
        Menu {
            Button {
                navigationState.subscriptionEditor = .create
            } label: {
                Label("subscriptions.add", systemImage: "plus.circle")
            }

            Button {
                uploadSubscriptionScreenshot()
            } label: {
                Label("subscriptions.upload_renewal_screenshot", systemImage: "envelope.open.fill")
            }
        } label: {
            Image(systemName: "plus")
                .fontWeight(.semibold)
        }
        .accessibilityLabel(Text("subscriptions.add"))
        .help(String(localized: "subscriptions.add_help"))
    }

    private var subscriptionList: some View {
        List(selection: $navigationState.selectedSubscriptionID) {
            if let summary = store.lastImportSummary {
                importStatusBanner(summary)
                    .listRowBackground(AppTheme.card)
            }

            if scopedSubscriptions.isEmpty {
                emptyState
                    .listRowBackground(AppTheme.card)
            } else {
                subscriptionAnomalySection

                let upcoming = upcomingSubscriptions
                if !upcoming.isEmpty {
                    Section("subscriptions.upcoming") {
                        ForEach(upcoming) { sub in
                            subscriptionNavigationRow(sub, highlight: true)
                        }
                    }
                }

                Section {
                    ForEach(scopedSubscriptions) { sub in
                        subscriptionNavigationRow(sub, highlight: false)
                    }

                    annualSummaryCard
                        .listRowBackground(AppTheme.card)
                } header: {
                    HStack {
                        Text("subscriptions.all")
                        Spacer()
                        Text(String(format: String(localized: "subscriptions.count_format"), scopedSubscriptions.count))
                    }
                } footer: {
                    Text(String(format: String(localized: "subscriptions.monthly_estimate_format"), AppFormatters.currency(monthlyEstimate)))
                }
            }
        }
        .autoLedgerListChrome()
        .navigationTitle("settings.subscriptions.title")
    }

    private var subscriptionAnomalySummary: SubscriptionAnomalySummary {
        store.unresolvedSubscriptionAnomalySummary(
            SubscriptionAnomalyDetector().analyze(
                subscriptions: scopedSubscriptions,
                transactions: store.visibleTransactions
            )
        )
    }

    @ViewBuilder
    private var subscriptionAnomalySection: some View {
        Section("subscriptions.anomaly.title") {
            if proEntitlement.canUse(.subscriptionAnomalyDetection) {
                let summary = subscriptionAnomalySummary
                if summary.anomalies.isEmpty && summary.renewalPressure.isEmpty {
                    Text("subscriptions.anomaly.empty")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.mutedInk)
                        .listRowBackground(AppTheme.card)
                } else {
                    ForEach(Array(summary.anomalies.prefix(3))) { anomaly in
                        subscriptionAnomalyRow(anomaly)
                            .listRowBackground(AppTheme.card)
                    }

                    ForEach(summary.renewalPressure.filter { $0.windowDays == 7 || $0.windowDays == 30 }) { pressure in
                        subscriptionRenewalPressureRow(pressure)
                            .listRowBackground(AppTheme.card)
                    }
                }
            } else {
                subscriptionAnomalyProGate
                    .listRowBackground(AppTheme.card)
            }
        }
    }

    private var subscriptionAnomalyProGate: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "bell.badge.fill")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(AppTheme.accent)
                    .frame(width: 42, height: 42)
                    .background(AppTheme.accent.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 5) {
                    Text("subscriptions.anomaly.pro.title")
                        .font(.headline)
                        .foregroundStyle(AppTheme.ink)
                    Text("subscriptions.anomaly.pro.body")
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.mutedInk)
                }
            }

            Button {
                isPresentingProSheet = true
            } label: {
                Label("pro.cta.view_plans", systemImage: "sparkles")
                    .font(.subheadline.weight(.bold))
                    .frame(maxWidth: .infinity, minHeight: 42)
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.accent)
        }
        .padding(.vertical, 6)
    }

    private func subscriptionAnomalyRow(_ anomaly: SubscriptionAnomaly) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: anomalyIcon(for: anomaly.kind))
                .font(.headline.weight(.bold))
                .foregroundStyle(anomaly.severity == .critical ? .red : AppTheme.accentSecondary)
                .frame(width: 36, height: 36)
                .background((anomaly.severity == .critical ? Color.red : AppTheme.accentSecondary).opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(anomalyTitle(for: anomaly.kind))
                    .font(.headline)
                    .foregroundStyle(AppTheme.ink)
                Text(anomalyMessage(for: anomaly))
                    .font(.caption)
                    .foregroundStyle(AppTheme.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    Button("subscriptions.anomaly.confirm") {
                        store.recordSubscriptionAnomalyDecision(
                            id: anomaly.id,
                            disposition: .confirmed
                        )
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AppTheme.accent)
                    .frame(minHeight: 44)

                    Button("subscriptions.anomaly.ignore") {
                        store.recordSubscriptionAnomalyDecision(
                            id: anomaly.id,
                            disposition: .ignored
                        )
                    }
                    .buttonStyle(.bordered)
                    .tint(AppTheme.mutedInk)
                    .frame(minHeight: 44)
                }
                .font(.caption.weight(.semibold))
                .padding(.top, 4)
            }
        }
        .padding(.vertical, 6)
    }

    private func subscriptionRenewalPressureRow(_ pressure: SubscriptionRenewalPressure) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "calendar.badge.clock")
                .font(.headline.weight(.bold))
                .foregroundStyle(AppTheme.accent)
                .frame(width: 36, height: 36)
                .background(AppTheme.accent.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text("subscriptions.anomaly.pressure")
                    .font(.headline)
                    .foregroundStyle(AppTheme.ink)
                Text(
                    String(
                        format: String(localized: "subscriptions.anomaly.pressure_format"),
                        pressure.windowDays,
                        AppFormatters.currency(pressure.totalAmount, code: pressure.currencyCode),
                        pressure.subscriptionCount
                    )
                )
                .font(.caption)
                .foregroundStyle(AppTheme.mutedInk)
            }
        }
        .padding(.vertical, 6)
    }

    private func anomalyTitle(for kind: SubscriptionAnomalyKind) -> LocalizedStringKey {
        switch kind {
        case .priceIncrease: return "subscriptions.anomaly.price_increase"
        case .duplicateCharge: return "subscriptions.anomaly.duplicate_charge"
        case .billingCycleDrift: return "subscriptions.anomaly.billing_cycle_drift"
        }
    }

    private func anomalyMessage(for anomaly: SubscriptionAnomaly) -> String {
        switch anomaly.kind {
        case .priceIncrease:
            return String(
                format: String(localized: "subscriptions.anomaly.price_increase_format"),
                anomaly.merchant,
                AppFormatters.currency(anomaly.previousAmount ?? 0, code: anomaly.currencyCode),
                AppFormatters.currency(anomaly.currentAmount ?? 0, code: anomaly.currencyCode)
            )
        case .duplicateCharge:
            return String(
                format: String(localized: "subscriptions.anomaly.duplicate_charge_format"),
                anomaly.merchant,
                AppFormatters.currency(anomaly.currentAmount ?? 0, code: anomaly.currencyCode)
            )
        case .billingCycleDrift:
            return String(
                format: String(localized: "subscriptions.anomaly.billing_cycle_drift_format"),
                anomaly.merchant,
                anomaly.expectedDate.map { AppFormatters.shortDateTime($0) } ?? "-",
                anomaly.actualDate.map { AppFormatters.shortDateTime($0) } ?? "-"
            )
        }
    }

    private func anomalyIcon(for kind: SubscriptionAnomalyKind) -> String {
        switch kind {
        case .priceIncrease: return "tag.fill"
        case .duplicateCharge: return "exclamationmark.2"
        case .billingCycleDrift: return "calendar.badge.exclamationmark"
        }
    }

    private var monthlyEstimate: Double {
        activeSubscriptions.reduce(0.0) { sum, sub in
            switch sub.period {
            case .weekly:  return sum + sub.amount * 4.33
            case .monthly: return sum + sub.amount
            case .yearly:  return sum + sub.amount / 12.0
            }
        }
    }

    private func subscriptionNavigationRow(_ sub: Subscription, highlight: Bool) -> some View {
        NavigationLink(value: sub.id) {
            subscriptionListRow(sub, highlight: highlight)
        }
        .tag(sub.id)
        .autoLedgerSelectableRowBackground(navigationState.selectedSubscriptionID == sub.id)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                deleteSubscription(sub)
            } label: {
                Label("common.delete", systemImage: "trash")
            }

            if sub.status != .canceled {
                Button(role: .destructive) {
                    updateSubscriptionStatus(sub, .canceled)
                } label: {
                    Label("subscriptions.cancel_subscription", systemImage: "xmark.circle")
                }
                .tint(.orange)
            }

            let toggleTitle: LocalizedStringKey = sub.status == .active ? "subscriptions.pause" : "subscriptions.resume"
            let toggleIcon = sub.status == .active ? "pause.circle" : "play.circle"
            Button {
                updateSubscriptionStatus(sub, sub.status == .active ? .paused : .active)
            } label: {
                Label(toggleTitle, systemImage: toggleIcon)
            }
            .tint(AppTheme.accent)
        }
        .contextMenu {
            Button {
                navigationState.selectedSubscriptionID = sub.id
            } label: {
                Label("common.edit", systemImage: "pencil")
            }

            if sub.status == .active {
                Button {
                    updateSubscriptionStatus(sub, .paused)
                } label: {
                    Label("subscriptions.pause", systemImage: "pause.circle")
                }
            } else {
                Button {
                    updateSubscriptionStatus(sub, .active)
                } label: {
                    Label("subscriptions.resume", systemImage: "play.circle")
                }
            }

            if sub.status != .canceled {
                Button(role: .destructive) {
                    updateSubscriptionStatus(sub, .canceled)
                } label: {
                    Label("subscriptions.cancel_subscription", systemImage: "xmark.circle")
                }
            }

            Button(role: .destructive) {
                deleteSubscription(sub)
            } label: {
                Label("common.delete", systemImage: "trash")
            }
        }
    }

    private func subscriptionListRow(_ sub: Subscription, highlight: Bool) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "repeat.circle.fill")
                .font(.title2)
                .foregroundStyle(highlight ? AppTheme.accentSecondary : AppTheme.accent)
                .frame(width: 40, height: 40)
                .background((highlight ? AppTheme.accentSecondary : AppTheme.accent).opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(sub.merchant)
                            .font(.headline)
                            .foregroundStyle(AppTheme.ink)

                        if !sub.planName.isEmpty {
                            Text(sub.planName)
                                .font(.caption)
                                .foregroundStyle(AppTheme.mutedInk)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)

                    VStack(alignment: .trailing, spacing: 4) {
                        Text(AppFormatters.currency(sub.amount, code: sub.currencyCode))
                            .font(.headline.weight(.bold))
                            .foregroundStyle(AppTheme.ink)
                            .lineLimit(1)

                        Text(sub.status.title)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(statusTint(for: sub.status))

                        if highlight {
                            Text(daysUntil(sub.nextChargedAt))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(AppTheme.accentSecondary))
                        }
                    }
                    .layoutPriority(2)
                }

                subscriptionScheduleLabel(sub)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .opacity(sub.status.isActive ? 1 : 0.72)
    }

    private func subscriptionScheduleLabel(_ sub: Subscription) -> some View {
        Text(
            "\(sub.period.title) · "
                + String(
                    format: String(localized: "subscriptions.next_charge_format"),
                    AppFormatters.shortDateTime(sub.nextChargedAt)
                )
        )
        .font(.caption)
        .foregroundStyle(AppTheme.mutedInk)
        .lineLimit(1)
        .minimumScaleFactor(0.82)
        .allowsTightening(true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var subscriptionDetail: some View {
        if let subscription = selectedSubscription {
            SubscriptionEditView(
                subscription: subscription,
                mode: .edit,
                annualPrice: annualPriceOverrides[subscription.id.uuidString],
                note: subscriptionNotes[subscription.id.uuidString] ?? "",
                usesNavigationStack: false,
                showsCancelButton: false,
                dismissesOnSave: false
            ) { updated, annualPrice, note in
                store.updateSubscription(updated)
                navigationState.selectedSubscriptionID = updated.id
                saveAnnualPrice(annualPrice, for: updated)
                saveNote(note, for: updated)
                store.requestAutomaticBackup()
            }
            .id(subscription.id)
            .autoLedgerScreenChrome()
        } else {
            ContentUnavailableView(
                "subscriptions.detail.empty.title",
                systemImage: "repeat.circle",
                description: Text("subscriptions.detail.empty.description")
            )
            .autoLedgerScreenChrome()
        }
    }

    private var upcomingSubscriptions: [Subscription] {
        store.upcomingSubscriptionsForCurrentLedger()
    }

    private var activeSubscriptions: [Subscription] {
        scopedSubscriptions.filter { $0.status.isActive }
    }

    @ViewBuilder
    private var upcomingSection: some View {
        let upcoming = upcomingSubscriptions
        if !upcoming.isEmpty {
            Text("subscriptions.upcoming")
                .font(.title3.weight(.bold))
                .foregroundStyle(AppTheme.ink)

            ForEach(upcoming) { sub in
                subscriptionCard(sub, highlight: true)
            }
        }
    }

    // MARK: - All

    private var allSubscriptionsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("subscriptions.all")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(AppTheme.ink)

                Spacer()

                Text(String(format: String(localized: "subscriptions.count_format"), scopedSubscriptions.count))
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.mutedInk)
            }

            let monthlyCost = activeSubscriptions.reduce(0.0) { sum, sub in
                switch sub.period {
                case .weekly:  return sum + sub.amount * 4.33
                case .monthly: return sum + sub.amount
                case .yearly:  return sum + sub.amount / 12.0
                }
            }
            Text(String(format: String(localized: "subscriptions.monthly_estimate_format"), AppFormatters.currency(monthlyCost)))
                .font(.subheadline)
                .foregroundStyle(AppTheme.accentSecondary)

            ForEach(scopedSubscriptions) { sub in
                subscriptionCard(sub, highlight: false)
            }

            annualSummaryCard
        }
    }

    private var annualSummaryCard: some View {
        let annualCost = activeSubscriptions.reduce(0.0) { $0 + estimatedAnnualCost(for: $1) }
        let monthlyCost = annualCost / 12.0
        let knownSavings = activeSubscriptions.reduce(0.0) { sum, sub in
            guard let suggestion = savingsSuggestion(for: sub) else { return sum }
            return sum + max(0, suggestion.savings)
        }

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("subscriptions.annual_overview")
                        .font(.headline)
                        .foregroundStyle(AppTheme.ink)
                    Text("subscriptions.annual_estimate")
                        .font(.caption)
                        .foregroundStyle(AppTheme.mutedInk)
                }

                Spacer()

                Text(AppFormatters.currency(annualCost))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(AppTheme.ink)
            }

            HStack(spacing: 10) {
                summaryPill(titleKey: "subscriptions.monthly_average", value: AppFormatters.currency(monthlyCost))
                summaryPill(titleKey: "subscriptions.optimizable", value: knownSavings > 0 ? AppFormatters.currency(knownSavings) : String(localized: "common.none"))
            }
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(AppTheme.card)
        )
    }

    private func summaryPill(titleKey: LocalizedStringKey, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(titleKey)
                .font(.caption2)
                .foregroundStyle(AppTheme.mutedInk)
            Text(value)
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(AppTheme.accent.opacity(0.08))
        )
    }

    private func importStatusBanner(_ summary: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(AppTheme.accent)
                .accessibilityHidden(true)

            Text(summary)
                .font(.subheadline)
                .foregroundStyle(AppTheme.ink)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AppTheme.card)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "common.import_status"))
        .accessibilityValue(summary)
    }

    // MARK: - Card

    private func subscriptionCard(_ sub: Subscription, highlight: Bool) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "repeat.circle.fill")
                .font(.title2)
                .foregroundStyle(highlight ? AppTheme.accentSecondary : AppTheme.accent)
                .frame(width: 40, height: 40)
                .background((highlight ? AppTheme.accentSecondary : AppTheme.accent).opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(sub.merchant)
                    .font(.headline)
                    .foregroundStyle(AppTheme.ink)

                if !sub.planName.isEmpty {
                    Text(sub.planName)
                        .font(.caption)
                        .foregroundStyle(AppTheme.mutedInk)
                }

                subscriptionScheduleLabel(sub)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 8) {
                HStack(spacing: 6) {
                    Button {
                        navigationState.subscriptionEditor = .edit(sub)
                    } label: {
                        Image(systemName: "pencil")
                            .font(.caption.weight(.bold))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(AppTheme.accent)
                    .background(AppTheme.accent.opacity(0.10))
                    .clipShape(Circle())
                    .help(String(localized: "subscriptions.edit_help"))

                    statusToggleButton(for: sub)

                    if sub.status != .canceled {
                        Button(role: .destructive) {
                            updateSubscriptionStatus(sub, .canceled)
                        } label: {
                            Image(systemName: "xmark.circle")
                                .font(.caption.weight(.bold))
                                .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.orange)
                        .background(Color.orange.opacity(0.10))
                        .clipShape(Circle())
                        .help(String(localized: "subscriptions.cancel_help"))
                    }

                    Button(role: .destructive) {
                        deleteSubscription(sub)
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption.weight(.bold))
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.red)
                    .background(Color.red.opacity(0.10))
                    .clipShape(Circle())
                    .help(String(localized: "subscriptions.delete_help"))
                }

                VStack(alignment: .trailing, spacing: 4) {
                    Text(AppFormatters.currency(sub.amount, code: sub.currencyCode))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(AppTheme.ink)

                    Text(sub.status.title)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(statusTint(for: sub.status))

                    if highlight {
                        Text(daysUntil(sub.nextChargedAt))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(AppTheme.accentSecondary))
                    }
                }
            }
        }
        .overlay(alignment: .bottomLeading) {
            if let suggestion = savingsSuggestion(for: sub), suggestion.savings > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "lightbulb.fill")
                    Text(
                        String(
                            format: String(localized: "subscriptions.annual_savings_short_format"),
                            AppFormatters.currency(suggestion.savings, code: sub.currencyCode)
                        )
                    )
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.accent)
                .padding(.horizontal, 18)
                .padding(.bottom, 10)
            }
        }
        .padding(18)
        .padding(.bottom, savingsSuggestion(for: sub)?.savings ?? 0 > 0 ? 24 : 0)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(AppTheme.card)
        )
        .opacity(sub.status.isActive ? 1 : 0.72)
        .contextMenu {
            Button {
                navigationState.subscriptionEditor = .edit(sub)
            } label: {
                Label("common.edit", systemImage: "pencil")
            }

            if sub.status == .active {
                Button {
                    updateSubscriptionStatus(sub, .paused)
                } label: {
                    Label("subscriptions.pause", systemImage: "pause.circle")
                }
            } else {
                Button {
                    updateSubscriptionStatus(sub, .active)
                } label: {
                    Label("subscriptions.resume", systemImage: "play.circle")
                }
            }

            if sub.status != .canceled {
                Button(role: .destructive) {
                    updateSubscriptionStatus(sub, .canceled)
                } label: {
                    Label("subscriptions.cancel_subscription", systemImage: "xmark.circle")
                }
            }

            Button(role: .destructive) {
                deleteSubscription(sub)
            } label: {
                Label("common.delete", systemImage: "trash")
            }
        }
    }

    // MARK: - Empty

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "repeat.circle")
                .font(.system(size: 48))
                .foregroundStyle(AppTheme.mutedInk.opacity(0.5))

            Text("subscriptions.empty.title")
                .font(.headline)
                .foregroundStyle(AppTheme.ink)

            Text("subscriptions.empty.description")
                .font(.subheadline)
                .foregroundStyle(AppTheme.mutedInk)
                .multilineTextAlignment(.center)

            SubscriptionThemedIconButton(
                titleKey: "subscriptions.add",
                systemImage: "plus.circle.fill",
                tint: AppTheme.accent,
                style: .wide
            ) {
                navigationState.subscriptionEditor = .create
            }

            SubscriptionThemedIconButton(
                titleKey: isImporting ? "inbox.import.processing" : "subscriptions.upload_renewal_screenshot",
                systemImage: isImporting ? "hourglass" : "envelope.open.fill",
                tint: AppTheme.accentSecondary,
                style: .wide,
                isDisabled: isImporting
            ) {
                uploadSubscriptionScreenshot()
            }
        }
        .padding(24)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(AppTheme.card)
        )
    }

    // MARK: - Helpers

    private func daysUntil(_ date: Date) -> String {
        let days = Calendar.current.dateComponents([.day], from: .now, to: date).day ?? 0
        if days <= 0 { return String(localized: "common.today") }
        if days == 1 { return String(localized: "common.tomorrow") }
        return String(format: String(localized: "common.days_later_format"), days)
    }

    private func estimatedAnnualCost(for sub: Subscription) -> Double {
        switch sub.period {
        case .weekly:  return sub.amount * 52.18
        case .monthly: return sub.amount * 12.0
        case .yearly:  return sub.amount
        }
    }

    private func savingsSuggestion(for sub: Subscription) -> (annualPrice: Double, savings: Double)? {
        guard sub.period == .monthly,
              let annualPrice = annualPriceOverrides[sub.id.uuidString],
              annualPrice > 0 else {
            return nil
        }
        return (annualPrice, sub.amount * 12.0 - annualPrice)
    }

    private func loadSupplementalSubscriptionData() {
        annualPriceOverrides = UserDefaults.standard.dictionary(forKey: annualPriceKey) as? [String: Double] ?? [:]
        subscriptionNotes = UserDefaults.standard.dictionary(forKey: subscriptionNotesKey) as? [String: String] ?? [:]
    }

    @ViewBuilder
    private func statusToggleButton(for sub: Subscription) -> some View {
        if sub.status == .active {
            Button {
                updateSubscriptionStatus(sub, .paused)
            } label: {
                Image(systemName: "pause")
                    .font(.caption.weight(.bold))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .foregroundStyle(AppTheme.accentSecondary)
            .background(AppTheme.accentSecondary.opacity(0.10))
            .clipShape(Circle())
            .help(String(localized: "subscriptions.pause_help"))
        } else {
            Button {
                updateSubscriptionStatus(sub, .active)
            } label: {
                Image(systemName: "play.fill")
                    .font(.caption.weight(.bold))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .foregroundStyle(AppTheme.accent)
            .background(AppTheme.accent.opacity(0.10))
            .clipShape(Circle())
            .help(String(localized: "subscriptions.resume_help"))
        }
    }

    private func statusTint(for status: SubscriptionStatus) -> Color {
        switch status {
        case .active: return AppTheme.accent
        case .paused: return AppTheme.accentSecondary
        case .canceled: return .red
        }
    }

    private func saveAnnualPrice(_ value: Double?, for sub: Subscription) {
        if let value, value > 0 {
            annualPriceOverrides[sub.id.uuidString] = value
        } else {
            annualPriceOverrides.removeValue(forKey: sub.id.uuidString)
        }
        UserDefaults.standard.set(annualPriceOverrides, forKey: annualPriceKey)
        store.recordSubscriptionMetadataChanged()
    }

    private func saveNote(_ value: String, for sub: Subscription) {
        let note = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if note.isEmpty {
            subscriptionNotes.removeValue(forKey: sub.id.uuidString)
        } else {
            subscriptionNotes[sub.id.uuidString] = note
        }
        UserDefaults.standard.set(subscriptionNotes, forKey: subscriptionNotesKey)
        store.recordSubscriptionMetadataChanged()
    }

    private func deleteSubscription(_ sub: Subscription) {
        store.deleteSubscription(sub)
        if navigationState.selectedSubscriptionID == sub.id {
            navigationState.selectedSubscriptionID = nil
        }
        annualPriceOverrides.removeValue(forKey: sub.id.uuidString)
        subscriptionNotes.removeValue(forKey: sub.id.uuidString)
        UserDefaults.standard.set(annualPriceOverrides, forKey: annualPriceKey)
        UserDefaults.standard.set(subscriptionNotes, forKey: subscriptionNotesKey)
        store.recordSubscriptionMetadataChanged()
    }

    private func updateSubscriptionStatus(_ sub: Subscription, _ status: SubscriptionStatus) {
        store.updateSubscriptionStatus(sub, status: status)
    }

    private func uploadSubscriptionScreenshot() {
        guard !isImporting else { return }
        isPresentingPhotoPicker = true
    }

    private func importPickedPhoto(_ item: PhotosPickerItem) async {
        isImporting = true
        defer {
            isImporting = false
            selectedPhoto = nil
        }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else { return }
            let text = try ocrService.recognizeText(from: data)
            store.importRecognizedText(text, notePrefix: String(localized: "subscriptions.renewal_screenshot_note"), originalImageData: data)
        } catch {
            store.setImportError(error.localizedDescription, imageSource: .photoLibrary)
        }
    }
}

private struct SubscriptionThemedIconButton: View {
    enum ButtonStyleVariant {
        case compact
        case wide
    }

    let titleKey: LocalizedStringKey
    let systemImage: String
    let tint: Color
    var style: ButtonStyleVariant = .compact
    var role: ButtonRole?
    var isDisabled = false
    let action: () -> Void

    var body: some View {
        Button(role: role) {
            action()
        } label: {
            switch style {
            case .compact:
                Image(systemName: systemImage)
                    .font(.caption.weight(.bold))
                    .frame(width: 28, height: 28)
            case .wide:
                Label(titleKey, systemImage: systemImage)
                    .font(.subheadline.weight(.bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(style == .wide ? .white : tint)
        .background(
            RoundedRectangle(cornerRadius: style == .wide ? 16 : 10, style: .continuous)
                .fill(style == .wide ? tint : tint.opacity(0.12))
        )
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.72 : 1)
    }
}

private struct SubscriptionEditView: View {
    @Environment(\.dismiss) private var dismiss

    let subscription: Subscription
    let mode: SubscriptionEditorPresentation.Mode
    let onSave: (Subscription, Double?, String) -> Void
    let usesNavigationStack: Bool
    let showsCancelButton: Bool
    let dismissesOnSave: Bool
    let onCancel: (() -> Void)?

    @State private var merchant: String
    @State private var planName: String
    @State private var period: SubscriptionPeriod
    @State private var amountText: String
    @State private var currencyCode: String
    @State private var lastChargedAt: Date
    @State private var nextChargedAt: Date
    @State private var status: SubscriptionStatus
    @State private var annualPriceText: String
    @State private var note: String

    init(
        subscription: Subscription,
        mode: SubscriptionEditorPresentation.Mode,
        annualPrice: Double?,
        note: String,
        usesNavigationStack: Bool = true,
        showsCancelButton: Bool = true,
        dismissesOnSave: Bool = true,
        onCancel: (() -> Void)? = nil,
        onSave: @escaping (Subscription, Double?, String) -> Void
    ) {
        self.subscription = subscription
        self.mode = mode
        self.onSave = onSave
        self.usesNavigationStack = usesNavigationStack
        self.showsCancelButton = showsCancelButton
        self.dismissesOnSave = dismissesOnSave
        self.onCancel = onCancel
        _merchant = State(initialValue: subscription.merchant)
        _planName = State(initialValue: subscription.planName)
        _period = State(initialValue: subscription.period)
        _amountText = State(initialValue: mode == .create ? "" : Self.text(from: subscription.amount))
        _currencyCode = State(initialValue: LedgerCurrencyOption.supportedCode(matching: subscription.currencyCode))
        _lastChargedAt = State(initialValue: subscription.lastChargedAt)
        _nextChargedAt = State(initialValue: subscription.nextChargedAt)
        _status = State(initialValue: subscription.status)
        _annualPriceText = State(initialValue: annualPrice.map(Self.text(from:)) ?? "")
        _note = State(initialValue: note)
    }

    var body: some View {
        if usesNavigationStack {
            NavigationStack {
                editContent
            }
        } else {
            editContent
        }
    }

    private var editContent: some View {
        Form {
                Section("subscriptions.edit.section.subscription") {
                    TextField("transaction_editor.merchant", text: $merchant)
                    TextField("subscriptions.edit.plan_name", text: $planName)
                    Picker("subscriptions.edit.period", selection: $period) {
                        ForEach(SubscriptionPeriod.allCases, id: \.self) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    TextField("transaction_editor.amount", text: $amountText)
                        .keyboardType(.decimalPad)
                    Picker("hotel_stay.review.currency", selection: $currencyCode) {
                        ForEach(LedgerCurrencyOption.common) { option in
                            Text(option.localizedTitle).tag(option.code)
                        }
                    }
                    Picker("subscriptions.edit.status", selection: $status) {
                        ForEach(SubscriptionStatus.allCases, id: \.self) { item in
                            Text(item.title).tag(item)
                        }
                    }
                }

                Section("subscriptions.edit.section.charge_dates") {
                    DatePicker("subscriptions.edit.last_charged", selection: $lastChargedAt, displayedComponents: [.date, .hourAndMinute])
                    DatePicker("subscriptions.edit.next_charge", selection: $nextChargedAt, displayedComponents: [.date, .hourAndMinute])
                }

                Section("subscriptions.edit.section.optimization") {
                    TextField("subscriptions.edit.annual_price_optional", text: $annualPriceText)
                        .keyboardType(.decimalPad)

                    if let savingsText {
                        Text(savingsText)
                            .font(.caption)
                            .foregroundStyle(AppTheme.accent)
                    }
                }

                Section("transaction_editor.note") {
                    TextField("subscriptions.edit.note_optional", text: $note, axis: .vertical)
                        .lineLimit(3...5)
                }
        }
            .autoLedgerFormChrome()
            .navigationTitle(mode == .create ? "subscriptions.add.title" : "subscriptions.edit.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if showsCancelButton {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("common.cancel") {
                            if let onCancel {
                                onCancel()
                            } else {
                                dismiss()
                            }
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("common.save") { save() }
                        .disabled(!canSave)
                }
            }
            .onChange(of: period) { _, newValue in
                nextChargedAt = newValue.nextDate(from: lastChargedAt)
            }
            .onChange(of: lastChargedAt) { _, newValue in
                nextChargedAt = period.nextDate(from: newValue)
            }
    }

    private var amount: Double? {
        Self.decimalValue(from: amountText)
    }

    private var annualPrice: Double? {
        Self.decimalValue(from: annualPriceText)
    }

    private var canSave: Bool {
        guard let amount else { return false }
        return !merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && amount > 0
    }

    private var savingsText: String? {
        guard period == .monthly, let amount, let annualPrice, annualPrice > 0 else { return nil }
        let savings = amount * 12.0 - annualPrice
        if savings > 0 {
            return String(
                format: String(localized: "subscriptions.annual_savings_full_format"),
                AppFormatters.currency(savings, code: currencyCode)
            )
        }
        return String(localized: "subscriptions.no_annual_savings")
    }

    private func save() {
        guard let amount else { return }
        let updated = Subscription(
            id: subscription.id,
            merchant: merchant.trimmingCharacters(in: .whitespacesAndNewlines),
            planName: planName.trimmingCharacters(in: .whitespacesAndNewlines),
            period: period,
            amount: amount,
            currencyCode: currencyCode,
            lastChargedAt: lastChargedAt,
            nextChargedAt: nextChargedAt,
            status: status,
            createdAt: subscription.createdAt
        )
        onSave(updated, annualPrice, note)
        if dismissesOnSave {
            dismiss()
        }
    }

    nonisolated private static func decimalValue(from text: String) -> Double? {
        let normalized = text
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "¥", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }
        return Double(normalized)
    }

    nonisolated private static func text(from amount: Double) -> String {
        String(format: "%.2f", amount)
    }
}

#Preview {
    NavigationStack {
        SubscriptionListView()
    }
    .environmentObject(LedgerStore())
    .environmentObject(AutoLedgerNavigationState())
}
