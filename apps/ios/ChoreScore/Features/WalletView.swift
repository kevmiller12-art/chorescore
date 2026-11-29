import SwiftUI
import ChoreScoreKit

struct WalletView: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", earned = "Earned", spent = "Spent", reserved = "Reserved"
        var id: String { rawValue }
    }

    @Environment(AppModel.self) private var model
    @State private var filter: Filter = .all
    @State private var showingPendingInfo = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    BalanceCard(wallet: model.wallet)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                Section {
                    row("Available", model.wallet.available, "checkmark.circle.fill", CS.success)
                    Button { showingPendingInfo.toggle() } label: {
                        row("Pending", model.wallet.pending, "hourglass", CS.reward, info: true)
                    }
                    .buttonStyle(.plain)
                    if showingPendingInfo {
                        Text(BrandCopy.pendingExplainer).font(.footnote).foregroundStyle(CS.muted)
                    }
                    row("Reserved for rewards", model.wallet.reserved, "lock.fill", CS.Palette.gold)
                    row("Lifetime earned", model.wallet.lifetimeEarned, "trophy.fill", CS.Palette.gold)
                    row("Earned this week", model.wallet.earnedThisWeek, "calendar", CS.muted)
                } header: {
                    Text("ScoreBank")
                }

                Section {
                    Picker("Filter", selection: $filter) {
                        ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if entries.isEmpty {
                        Text("No activity yet. Complete a task to get started.").foregroundStyle(CS.muted)
                    }
                    ForEach(entries) { event in
                        LedgerRow(event: event)
                    }
                } header: {
                    Text("Activity")
                }
            }
            .scrollContentBackground(.hidden)
            .background(CS.background.ignoresSafeArea())
            .navigationTitle("Wallet")
            .refreshable { await model.refresh() }
        }
    }

    private var entries: [PointEvent] {
        switch filter {
        case .all: return model.ledger
        case .earned: return model.ledger.filter { $0.postedDelta > 0 }
        case .spent: return model.ledger.filter { $0.postedDelta < 0 }
        case .reserved: return model.ledger.filter { $0.reservedDelta != 0 }
        }
    }

    private func row(_ title: String, _ value: Int, _ symbol: String, _ tint: Color, info: Bool = false) -> some View {
        HStack {
            Label {
                HStack(spacing: 4) {
                    Text(title)
                    if info { Image(systemName: "info.circle").font(.caption).foregroundStyle(CS.muted) }
                }
            } icon: {
                Image(systemName: symbol).foregroundStyle(tint)
            }
            Spacer()
            Text(value.pts).font(.body.weight(.semibold)).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

struct LedgerRow: View {
    let event: PointEvent

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(event.memo).font(.body.weight(.medium)).foregroundStyle(CS.foreground)
                Text("\(event.type.title) · \(event.createdAt.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(CS.muted)
            }
            Spacer()
            VStack(alignment: .trailing) {
                if event.postedDelta != 0 {
                    Text(signed(event.postedDelta))
                        .font(CS.Typeface.chip)
                        .foregroundStyle(event.postedDelta > 0 ? CS.success : CS.foreground)
                }
                if event.reservedDelta != 0 {
                    Text(event.reservedDelta > 0 ? "\(event.reservedDelta.formatted()) held" : "\((-event.reservedDelta).formatted()) released")
                        .font(.caption).foregroundStyle(CS.muted)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func signed(_ value: Int) -> String {
        value > 0 ? "+\(value.formatted())" : "−\((-value).formatted())"
    }
}
