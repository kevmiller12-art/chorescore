import SwiftUI
import ChoreScoreKit

struct RewardsView: View {
    @Environment(AppModel.self) private var model
    @State private var category: RewardCategory?
    @State private var showingEditor = false

    private let columns = [GridItem(.adaptive(minimum: 160), spacing: CS.Space.m)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: CS.Space.xl) {
                    Text(BrandCopy.promise).font(.subheadline.weight(.semibold)).foregroundStyle(CS.muted)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: CS.Space.s) {
                            chip(nil, title: "All")
                            ForEach(categories) { chip($0, title: $0.title) }
                        }
                    }

                    if filtered.isEmpty {
                        EmptyStateView(symbol: "gift", title: "No rewards yet.",
                                       message: model.isAdmin ? "Add one your household will love." : "Ask an admin to add some.")
                    } else {
                        LazyVGrid(columns: columns, spacing: CS.Space.m) {
                            ForEach(filtered) { reward in
                                NavigationLink(value: RewardRoute(id: reward.id)) {
                                    RewardCard(reward: reward, available: model.wallet.available)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    let mine = model.redemptions.filter { $0.memberID == model.me?.id }
                    let others = model.isAdmin ? model.redemptions.filter { $0.memberID != model.me?.id } : []
                    if !mine.isEmpty { redemptionList("My requests", mine) }
                    if !others.isEmpty { redemptionList("Household requests", others) }

                    Text(BrandCopy.householdFunded).font(.caption).foregroundStyle(CS.muted)
                }
                .padding(CS.Space.l)
            }
            .background(CS.background.ignoresSafeArea())
            .navigationTitle("Rewards")
            .refreshable { await model.refresh() }
            .navigationDestination(for: RewardRoute.self) { RewardDetailView(rewardID: $0.id) }
            .navigationDestination(for: RedemptionRoute.self) { RedemptionDetailView(redemptionID: $0.id) }
            .toolbar {
                if model.isAdmin {
                    ToolbarItem(placement: .primaryAction) {
                        Button { showingEditor = true } label: { Label("New reward", systemImage: "plus") }
                    }
                }
            }
            .sheet(isPresented: $showingEditor) { RewardEditorView(reward: nil) }
        }
    }

    private var categories: [RewardCategory] {
        RewardCategory.allCases.filter { cat in model.rewards.contains { $0.category == cat } }
    }

    private var filtered: [Reward] {
        model.rewards.filter { category == nil || $0.category == category }
    }

    private func chip(_ value: RewardCategory?, title: String) -> some View {
        let selected = category == value
        return Button { category = value } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .foregroundStyle(selected ? CS.Palette.navy : CS.foreground)
                .background(selected ? CS.Palette.lime : CS.surface, in: Capsule())
                .overlay(Capsule().stroke(selected ? Color.clear : CS.border))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func redemptionList(_ title: String, _ items: [Redemption]) -> some View {
        VStack(alignment: .leading, spacing: CS.Space.m) {
            SectionHeader(title: title)
            VStack(spacing: 0) {
                ForEach(items) { redemption in
                    NavigationLink(value: RedemptionRoute(id: redemption.id)) {
                        RedemptionRow(redemption: redemption, member: model.member(redemption.memberID))
                    }
                    .buttonStyle(.plain)
                    if redemption.id != items.last?.id { Divider() }
                }
            }
            .csCard()
        }
    }
}

struct RewardDetailView: View {
    let rewardID: UUID
    @Environment(AppModel.self) private var model
    @State private var confirming = false
    @State private var editing = false
    @State private var working = false
    @State private var requestKey = UUID().uuidString

    private var reward: Reward? { model.rewards.first { $0.id == rewardID } }

    var body: some View {
        Group {
            if let reward, let me = model.me {
                let estimate = GoalEstimate.calculate(available: model.wallet.available, target: reward.cost, weeklyRate: model.wallet.earnedThisWeek)
                ScrollView {
                    VStack(alignment: .leading, spacing: CS.Space.xl) {
                        VStack(alignment: .leading, spacing: CS.Space.m) {
                            Image(systemName: reward.category.symbol)
                                .font(.system(size: 40, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 84, height: 84)
                                .background(CS.Palette.violet, in: RoundedRectangle(cornerRadius: 22))
                            Text(reward.name).font(.largeTitle.weight(.heavy)).foregroundStyle(CS.foreground)
                            Text(reward.cost.pts).font(CS.Typeface.counter).foregroundStyle(CS.reward)
                            if !reward.details.isEmpty { Text(reward.details).foregroundStyle(CS.foreground) }
                        }

                        VStack(alignment: .leading, spacing: CS.Space.m) {
                            HStack {
                                ProgressRing(progress: estimate.progress, lineWidth: 8, tint: CS.reward).frame(width: 52, height: 52)
                                VStack(alignment: .leading) {
                                    Text(estimate.remaining == 0 ? BrandCopy.rewardUnlocked : "\(estimate.remaining.formatted()) points to go")
                                        .font(.headline)
                                    Text("You have \(model.wallet.available.pts) available").font(.subheadline).foregroundStyle(CS.muted)
                                    if let weeks = estimate.estimatedWeeks, weeks > 0 {
                                        Text("About \(weeks) \(weeks == 1 ? "week" : "weeks") at this pace (estimate)").font(.caption).foregroundStyle(CS.muted)
                                    }
                                }
                            }
                            Button(model.goalReward?.id == reward.id ? "Remove as my goal" : "Set as my goal") {
                                model.setGoal(model.goalReward?.id == reward.id ? nil : reward)
                            }
                            .buttonStyle(.csSecondary)
                        }
                        .csCard()

                        if !reward.fulfillmentNotes.isEmpty || reward.quantityRemaining != nil || reward.adultsOnly {
                            VStack(alignment: .leading, spacing: CS.Space.s) {
                                SectionHeader(title: "Details")
                                if !reward.fulfillmentNotes.isEmpty { Label(reward.fulfillmentNotes, systemImage: "info.circle") }
                                if let quantity = reward.quantityRemaining { Label("\(quantity) left", systemImage: "number") }
                                if reward.adultsOnly { Label("Adults only", systemImage: "person.badge.shield.checkmark") }
                            }
                            .font(.subheadline)
                            .csCard()
                        }

                        if Permissions.canRequest(me, reward: reward) {
                            Button {
                                confirming = true
                            } label: {
                                if working { ProgressView() } else { Text("Redeem for \(reward.cost.pts)") }
                            }
                            .buttonStyle(.csPrimary)
                            .disabled(working || estimate.remaining > 0 || reward.quantityRemaining == 0)
                        }
                        Text(BrandCopy.householdFunded).font(.caption).foregroundStyle(CS.muted)
                    }
                    .padding(CS.Space.l)
                }
                .toolbar {
                    if model.isAdmin {
                        ToolbarItem(placement: .primaryAction) { Button("Edit") { editing = true } }
                    }
                }
                .sheet(isPresented: $editing) { RewardEditorView(reward: reward) }
                .confirmationDialog("Redeem \(reward.name)?", isPresented: $confirming, titleVisibility: .visible) {
                    Button("Reserve \(reward.cost.pts)") { request(reward) }
                } message: {
                    Text("Your points are reserved until an admin approves. You can cancel while it's pending. \(BrandCopy.householdFunded)")
                }
            } else {
                EmptyStateView(symbol: "gift", title: "This reward isn't available.")
            }
        }
        .background(CS.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
    }

    private func request(_ reward: Reward) {
        working = true
        Task {
            if await model.perform(success: BrandCopy.redemptionRequested, {
                try await model.service.requestRedemption(rewardID: reward.id, expectedCost: reward.cost, idempotencyKey: requestKey)
            }) != nil {
                requestKey = UUID().uuidString
            }
            working = false
        }
    }
}

struct RedemptionDetailView: View {
    let redemptionID: UUID
    @Environment(AppModel.self) private var model
    @State private var working = false
    @State private var showingRefund = false
    @State private var refundReason = ""
    @State private var key = UUID().uuidString

    private var redemption: Redemption? { model.redemptions.first { $0.id == redemptionID } }

    var body: some View {
        Group {
            if let redemption, let me = model.me, let household = model.household {
                let canDecide = Permissions.canReviewRedemption(me, redemption: redemption, household: household)
                ScrollView {
                    VStack(alignment: .leading, spacing: CS.Space.xl) {
                        VStack(alignment: .leading, spacing: CS.Space.s) {
                            RedemptionBadge(status: redemption.status)
                            Text(redemption.rewardName).font(.largeTitle.weight(.heavy)).foregroundStyle(CS.foreground)
                            Text(redemption.costSnapshot.pts).font(CS.Typeface.counter).foregroundStyle(CS.reward)
                            if let member = model.member(redemption.memberID) {
                                Label("Requested by \(member.displayName)", systemImage: "person").font(.subheadline).foregroundStyle(CS.muted)
                            }
                            Text("Requested \(redemption.requestedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(CS.muted)
                        }

                        Text(statusExplainer(redemption.status)).foregroundStyle(CS.foreground).csCard()

                        if redemption.status == .requested && canDecide {
                            HStack(spacing: CS.Space.m) {
                                Button("Decline") { act { try await model.service.reviewRedemption(id: redemption.id, approve: false, note: nil, expectedVersion: redemption.version, idempotencyKey: key) } }
                                    .buttonStyle(.csSecondary)
                                Button("Approve") { act(celebrate: true) { try await model.service.reviewRedemption(id: redemption.id, approve: true, note: nil, expectedVersion: redemption.version, idempotencyKey: key) } }
                                    .buttonStyle(.csPrimary)
                            }
                        }
                        if redemption.status == .requested && (redemption.memberID == me.id || me.role.isAdmin) {
                            Button("Cancel request", role: .destructive) {
                                act { try await model.service.cancelRedemption(id: redemption.id, expectedVersion: redemption.version, idempotencyKey: key) }
                            }
                            .buttonStyle(.csDestructive)
                        }
                        if redemption.status == .approved && canDecide {
                            Button("Mark fulfilled") {
                                act(celebrate: true) { try await model.service.fulfillRedemption(id: redemption.id, expectedVersion: redemption.version, idempotencyKey: key) }
                            }
                            .buttonStyle(.csPrimary)
                        }
                        if (redemption.status == .approved || redemption.status == .fulfilled) && Permissions.canAdjustPoints(me) {
                            Button("Refund points") { showingRefund = true }.buttonStyle(.csSecondary)
                        }
                    }
                    .disabled(working)
                    .padding(CS.Space.l)
                }
                .alert("Refund \(redemption.costSnapshot.pts)?", isPresented: $showingRefund) {
                    TextField("Reason", text: $refundReason)
                    Button("Refund") {
                        let reason = refundReason
                        act { try await model.service.refundRedemption(id: redemption.id, reason: reason, expectedVersion: redemption.version, idempotencyKey: key) }
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Points go back to the member once. This can't be repeated.")
                }
            } else {
                EmptyStateView(symbol: "gift", title: "This request isn't available.")
            }
        }
        .background(CS.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
    }

    private func statusExplainer(_ status: RedemptionStatus) -> String {
        switch status {
        case .requested: return "\(BrandCopy.redemptionRequested) The points are reserved and can't be spent elsewhere while this is pending."
        case .approved: return "\(BrandCopy.rewardUnlocked) Points have been spent. Mark it fulfilled once it happens."
        case .fulfilled: return BrandCopy.fulfilled
        case .declined: return "This request was declined, and the reserved points were released."
        case .canceled: return "This request was canceled, and the reserved points were released."
        case .refunded: return "This reward was refunded. The points were returned once."
        }
    }

    private func act(celebrate: Bool = false, _ operation: @escaping () async throws -> Redemption) {
        working = true
        Task {
            let result = await model.perform(celebrate: celebrate, operation)
            if let result {
                key = UUID().uuidString
                model.show(result.status == .fulfilled ? BrandCopy.fulfilled : "Request \(result.status.title.lowercased()).")
            }
            working = false
        }
    }
}
