import SwiftUI
import ChoreScoreKit

struct TaskRoute: Hashable { let id: UUID }
struct RewardRoute: Hashable { let id: UUID }
struct RedemptionRoute: Hashable { let id: UUID }

struct BoardView: View {
    @Environment(AppModel.self) private var model
    @State private var showingInbox = false
    @State private var showingSettings = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: CS.Space.xl) {
                    header
                    if model.loadState == .loading && model.tasks.isEmpty {
                        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 60)
                    } else if case .failed(let message) = model.loadState {
                        errorCard(message)
                    } else {
                        BalanceCard(wallet: model.wallet)
                        GoalCard()
                        metrics
                        if !model.reviewQueue.isEmpty || !model.redemptionQueue.isEmpty { reviewSection }
                        todaySection
                    }
                }
                .padding(.horizontal, CS.Space.l)
                .padding(.bottom, CS.Space.xxl)
            }
            .background(CS.background.ignoresSafeArea())
            .refreshable { await model.refresh() }
            .navigationDestination(for: TaskRoute.self) { TaskDetailView(taskID: $0.id) }
            .navigationDestination(for: RewardRoute.self) { RewardDetailView(rewardID: $0.id) }
            .navigationDestination(for: RedemptionRoute.self) { RedemptionDetailView(redemptionID: $0.id) }
            .sheet(isPresented: $showingInbox) { InboxView() }
            .sheet(isPresented: $showingSettings) { NavigationStack { SettingsView() } }
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: CS.Space.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.household?.name ?? "")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(CS.muted)
                Text("Hi \(model.me?.displayName ?? ""). \(BrandCopy.boardGreeting)")
                    .font(.title2.weight(.heavy)).foregroundStyle(CS.foreground)
            }
            Spacer()
            Button { showingInbox = true } label: {
                Image(systemName: model.unreadCount > 0 ? "bell.badge.fill" : "bell")
                    .font(.title3)
                    .frame(width: 44, height: 44)
                    .foregroundStyle(CS.foreground)
            }
            .accessibilityLabel(model.unreadCount > 0 ? "Notifications, \(model.unreadCount) unread" : "Notifications")
            if let me = model.me {
                Button { showingSettings = true } label: { MemberAvatar(member: me, size: 40) }
                    .accessibilityLabel("Profile and settings")
            }
        }
        .padding(.top, CS.Space.m)
    }

    private var metrics: some View {
        let approvedCount = model.myTasks.filter { $0.status == .approved }.count
        let fulfilled = model.redemptions.filter { $0.memberID == model.me?.id && $0.status == .fulfilled }.count
        return HStack(spacing: CS.Space.m) {
            MetricTile(value: model.wallet.lifetimeEarned.formatted(), label: "Lifetime", symbol: "trophy.fill", tint: CS.Palette.gold)
            MetricTile(value: "\(approvedCount)", label: "Approved", symbol: "checkmark.seal.fill", tint: CS.success)
            MetricTile(value: "\(fulfilled)", label: "Rewards", symbol: "gift.fill", tint: CS.reward)
        }
    }

    private var reviewSection: some View {
        VStack(alignment: .leading, spacing: CS.Space.m) {
            SectionHeader(title: "Needs your review", trailing: "\(model.reviewQueue.count + model.redemptionQueue.count)")
            VStack(spacing: 0) {
                ForEach(model.reviewQueue) { task in
                    NavigationLink(value: TaskRoute(id: task.id)) {
                        TaskRow(task: task, assignee: model.member(task.assigneeID))
                    }
                    .buttonStyle(.plain)
                    if task.id != model.reviewQueue.last?.id || !model.redemptionQueue.isEmpty { Divider() }
                }
                ForEach(model.redemptionQueue) { redemption in
                    NavigationLink(value: RedemptionRoute(id: redemption.id)) {
                        RedemptionRow(redemption: redemption, member: model.member(redemption.memberID))
                    }
                    .buttonStyle(.plain)
                    if redemption.id != model.redemptionQueue.last?.id { Divider() }
                }
            }
            .csCard()
        }
    }

    private var todaySection: some View {
        VStack(alignment: .leading, spacing: CS.Space.m) {
            SectionHeader(title: "Today")
            let today = model.todayTasks.filter { $0.status != .submitted || !model.reviewQueue.contains($0) }
            if today.isEmpty {
                EmptyStateView(symbol: "checkmark.circle.fill", title: BrandCopy.emptyTasks).csCard()
            } else {
                VStack(spacing: 0) {
                    ForEach(today) { task in
                        NavigationLink(value: TaskRoute(id: task.id)) {
                            TaskRow(task: task, assignee: model.isAdmin ? model.member(task.assigneeID) : nil)
                        }
                        .buttonStyle(.plain)
                        if task.id != today.last?.id { Divider() }
                    }
                }
                .csCard()
            }
        }
    }

    private func errorCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: CS.Space.m) {
            Label("We couldn't load your board.", systemImage: "wifi.exclamationmark").font(.headline)
            Text(message).font(.subheadline).foregroundStyle(CS.muted)
            Button("Try again") { Task { await model.refresh() } }.buttonStyle(.csSecondary)
        }
        .csCard()
    }
}

struct BalanceCard: View {
    let wallet: WalletSummary

    var body: some View {
        VStack(alignment: .leading, spacing: CS.Space.m) {
            HStack {
                Text("AVAILABLE SCOREPOINTS").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(CS.Palette.lime)
                Spacer()
                Wordmark(size: 16)
            }
            Text(wallet.available.pts)
                .font(CS.Typeface.balance)
                .foregroundStyle(.white)
                .contentTransition(.numericText(value: Double(wallet.available)))
                .animation(.snappy, value: wallet.available)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            HStack(spacing: CS.Space.l) {
                Label("\(wallet.pending.formatted()) pending", systemImage: "hourglass")
                Label("\(wallet.earnedThisWeek.formatted()) this week", systemImage: "arrow.up.right")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white.opacity(0.8))
        }
        .padding(CS.Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CS.Palette.navy, in: RoundedRectangle(cornerRadius: CS.Radius.card))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Available, \(wallet.available) points. \(wallet.pending) pending. \(wallet.earnedThisWeek) earned this week.")
    }
}

struct GoalCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let reward = target {
            let estimate = GoalEstimate.calculate(available: model.wallet.available, target: reward.cost,
                                                  weeklyRate: model.wallet.earnedThisWeek)
            NavigationLink(value: RewardRoute(id: reward.id)) {
                HStack(spacing: CS.Space.l) {
                    ZStack {
                        ProgressRing(progress: estimate.progress, lineWidth: 8, tint: CS.reward)
                        Image(systemName: reward.category.symbol).font(.title3.weight(.semibold)).foregroundStyle(CS.reward)
                    }
                    .frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.goalReward == nil ? "NEXT REWARD" : "YOUR GOAL")
                            .font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(CS.reward)
                        Text(reward.name).font(.headline).foregroundStyle(CS.foreground)
                        Text(estimate.remaining == 0 ? BrandCopy.rewardUnlocked : "\(estimate.remaining.formatted()) points to go")
                            .font(.subheadline).foregroundStyle(CS.muted)
                        if let weeks = estimate.estimatedWeeks, weeks > 0 {
                            Text("About \(weeks) \(weeks == 1 ? "week" : "weeks") at this pace (estimate)")
                                .font(.caption).foregroundStyle(CS.muted)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(CS.muted)
                }
                .csCard()
            }
            .buttonStyle(.plain)
        }
    }

    /// The member's chosen goal, otherwise the cheapest eligible reward they can't afford yet.
    private var target: Reward? {
        if let goal = model.goalReward { return goal }
        guard let me = model.me else { return nil }
        let eligible = model.rewards.filter { $0.isEligible(me) }
        return eligible.first { $0.cost > model.wallet.available } ?? eligible.last
    }
}

struct MetricTile: View {
    let value: String
    let label: String
    let symbol: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(value).font(CS.Typeface.counter).foregroundStyle(CS.foreground).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.caption).foregroundStyle(CS.muted)
        }
        .padding(CS.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CS.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(CS.border))
        .accessibilityElement(children: .combine)
    }
}

struct RedemptionRow: View {
    let redemption: Redemption
    var member: Member?

    var body: some View {
        HStack(spacing: CS.Space.m) {
            Image(systemName: "gift.fill")
                .frame(width: 40, height: 40)
                .foregroundStyle(.white)
                .background(CS.Palette.violet, in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text(redemption.rewardName).font(.body.weight(.semibold)).foregroundStyle(CS.foreground)
                HStack(spacing: 6) {
                    if let member { Text(member.displayName).foregroundStyle(CS.muted) }
                    RedemptionBadge(status: redemption.status)
                }
                .font(.caption)
            }
            Spacer()
            Text(redemption.costSnapshot.pts).font(CS.Typeface.chip).foregroundStyle(CS.reward)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
