import Foundation

/// All demo data held by the in-memory service. Synthetic only; never real child data.
public struct DemoStore: Sendable {
    public var households: [Household] = []
    public var members: [Member] = []
    public var invitations: [Invitation] = []
    public var templates: [TaskTemplate] = []
    public var assignments: [TaskAssignment] = []
    public var occurrences: [UUID: TaskOccurrence] = [:]
    public var occurrenceKeys: [String: UUID] = [:]
    public var events: [PointEvent] = []
    public var rewards: [Reward] = []
    public var redemptions: [Redemption] = []
    public var inbox: [InboxItem] = []
    public var audit: [AuditEvent] = []

    public init() {}
}

/// Demo implementation of `ChoreScoreService`.
///
/// Being an actor gives every operation the same guarantee the real backend gets from a database transaction with a
/// wallet lock: each call runs to completion before the next starts, so balance checks and ledger writes cannot
/// interleave. It enforces the same permission, state machine, versioning and idempotency rules the Supabase
/// functions must enforce.
public actor InMemoryChoreScoreService: ChoreScoreService {
    private var store: DemoStore
    private var sessionMemberID: UUID?
    private var idempotency: [String: (hash: String, resultID: UUID)] = [:]
    private let now: @Sendable () -> Date

    public init(store: DemoStore, now: @escaping @Sendable () -> Date = { Date() }) {
        self.store = store
        self.now = now
    }

    /// A service pre-loaded with the demo households.
    public static func demo(now: @escaping @Sendable () -> Date = { Date() }) -> InMemoryChoreScoreService {
        InMemoryChoreScoreService(store: DemoSeed.makeStore(now: now()), now: now)
    }

    // MARK: - Account (not available in the demo)

    public nonisolated var isDemo: Bool { true }

    public func isAuthenticated() async -> Bool { true }

    public func sendEmailCode(to email: String) async throws {
        throw ChoreScoreError.validation("Sign-in isn't available in the demo.")
    }

    public func verifyEmailCode(email: String, code: String) async throws {
        throw ChoreScoreError.validation("Sign-in isn't available in the demo.")
    }

    public func pairChildDevice(code: String) async throws -> Member {
        throw ChoreScoreError.validation("Device pairing isn't available in the demo.")
    }

    public func acceptInvitation(code: String, displayName: String) async throws -> Member {
        throw ChoreScoreError.validation("Invites aren't available in the demo.")
    }

    public func createChildPairingCode(childID: UUID) async throws -> String {
        let me = try actor()
        guard me.role.isAdmin, store.members.contains(where: { $0.id == childID && $0.householdID == me.householdID && $0.isChild }) else {
            throw ChoreScoreError.forbidden("Only a guardian can connect a child's device.")
        }
        return "12345678"
    }

    public func signOutAccount() async {
        sessionMemberID = nil
    }

    // MARK: - Session

    public func demoProfiles() async -> [DemoProfile] {
        store.members.filter(\.isActive).compactMap { member in
            guard let household = store.households.first(where: { $0.id == member.householdID }) else { return nil }
            return DemoProfile(member: member, householdName: household.name)
        }
    }

    public func signIn(memberID: UUID) async throws -> Member {
        guard let member = store.members.first(where: { $0.id == memberID && $0.isActive }) else {
            throw ChoreScoreError.unauthenticated
        }
        sessionMemberID = member.id
        return member
    }

    public func signOut() async {
        sessionMemberID = nil
    }

    public func currentMember() async throws -> Member {
        try actor()
    }

    public func createHousehold(name: String, mode: HouseholdMode, ownerName: String, timeZoneID: String,
                                includeStarterTasks: Bool) async throws -> Member {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedOwner = ownerName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, trimmedName.count <= 60 else { throw ChoreScoreError.validation("Give your board a name.") }
        guard !trimmedOwner.isEmpty, trimmedOwner.count <= 40 else { throw ChoreScoreError.validation("Add your name.") }
        guard TimeZone(identifier: timeZoneID) != nil else { throw ChoreScoreError.validation("Choose a valid time zone.") }

        let household = Household(name: trimmedName, mode: mode, timeZoneID: timeZoneID)
        let owner = Member(householdID: household.id, displayName: trimmedOwner, role: .owner, avatarSymbol: "star.circle.fill")
        store.households.append(household)
        store.members.append(owner)
        if includeStarterTasks {
            store.templates.append(contentsOf: DemoSeed.starterTemplates(householdID: household.id))
            store.rewards.append(contentsOf: DemoSeed.starterRewards(householdID: household.id, mode: mode))
        }
        audit(household.id, owner.id, "household.create", household.id.uuidString)
        sessionMemberID = owner.id
        return owner
    }

    // MARK: - Household and team

    public func household() async throws -> Household {
        try currentHousehold()
    }

    public func updateApprovalSettings(adultsCanApprove: Bool, selfApprovalAllowed: Bool) async throws -> Household {
        let me = try actor()
        guard Permissions.canManageHousehold(me) else { throw ChoreScoreError.forbidden("Only the board owner can change approval rules.") }
        guard let index = store.households.firstIndex(where: { $0.id == me.householdID }) else { throw ChoreScoreError.notFound }
        store.households[index].adultsCanApprove = adultsCanApprove
        store.households[index].selfApprovalAllowed = selfApprovalAllowed
        audit(me.householdID, me.id, "household.approval_settings", me.householdID.uuidString)
        return store.households[index]
    }

    public func members() async throws -> [Member] {
        let me = try actor()
        return store.members.filter { $0.householdID == me.householdID && $0.isActive }
    }

    public func invitations() async throws -> [Invitation] {
        let me = try actor()
        guard Permissions.canInvite(me) else { return [] }
        return store.invitations.filter { $0.householdID == me.householdID && !$0.revoked }
    }

    public func inviteAdult(email: String, role: MemberRole) async throws -> Invitation {
        let me = try actor()
        guard Permissions.canInvite(me) else { throw ChoreScoreError.forbidden("Only admins can invite people.") }
        guard role == .adult || role == .coAdmin else { throw ChoreScoreError.validation("Invitations are for adults. Add children as managed profiles.") }
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard Self.isPlausibleEmail(trimmed) else { throw ChoreScoreError.validation("Enter a valid email address.") }
        let open = store.invitations.filter { $0.householdID == me.householdID && !$0.revoked && !$0.isExpired }
        guard !open.contains(where: { $0.email == trimmed }) else { throw ChoreScoreError.conflict("There's already an open invite for that email.") }
        guard open.count < 20 else { throw ChoreScoreError.rateLimited }
        let invitation = Invitation(id: UUID(), householdID: me.householdID, email: trimmed, role: role,
                                    createdAt: now(), expiresAt: now().addingTimeInterval(7 * 86_400), revoked: false,
                                    shareCode: "DEMO-INVITE")
        store.invitations.append(invitation)
        audit(me.householdID, me.id, "invitation.create", invitation.id.uuidString)
        return invitation
    }

    public func revokeInvitation(id: UUID) async throws {
        let me = try actor()
        guard Permissions.canInvite(me) else { throw ChoreScoreError.forbidden("Only admins can manage invites.") }
        guard let index = store.invitations.firstIndex(where: { $0.id == id && $0.householdID == me.householdID }) else {
            throw ChoreScoreError.notFound
        }
        store.invitations[index].revoked = true
        audit(me.householdID, me.id, "invitation.revoke", id.uuidString)
    }

    public func addChildProfile(displayName: String, ageBand: AgeBand, guardianConsent: Bool) async throws -> Member {
        let me = try actor()
        let home = try currentHousehold()
        guard Permissions.canManageChildProfiles(me, household: home) else {
            throw ChoreScoreError.forbidden("Only a parent or guardian on a family board can add child profiles.")
        }
        guard guardianConsent else { throw ChoreScoreError.validation("A parent or guardian needs to give consent first.") }
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 24 else { throw ChoreScoreError.validation("Use a first name or nickname, up to 24 characters.") }
        let child = Member(householdID: home.id, displayName: name, role: .child, ageBand: ageBand, guardianIDs: [me.id],
                           consentRecordedAt: now(), avatarSymbol: "face.smiling")
        store.members.append(child)
        audit(home.id, me.id, "member.child_create", child.id.uuidString)
        return child
    }

    public func removeMember(id: UUID) async throws {
        let me = try actor()
        guard Permissions.canInvite(me) else { throw ChoreScoreError.forbidden("Only admins can remove members.") }
        guard let index = store.members.firstIndex(where: { $0.id == id && $0.householdID == me.householdID && $0.isActive }) else {
            throw ChoreScoreError.notFound
        }
        let target = store.members[index]
        guard target.role != .owner else { throw ChoreScoreError.forbidden("Transfer ownership before removing the owner.") }
        guard target.id != me.id else { throw ChoreScoreError.validation("You can't remove yourself here.") }
        if me.role == .coAdmin && target.role == .coAdmin { throw ChoreScoreError.forbidden("Only the owner can remove a co-admin.") }
        store.members[index].isActive = false
        // Open tasks for a removed member are canceled; approved history is kept.
        for (occurrenceID, occurrence) in store.occurrences where occurrence.assigneeID == id && (occurrence.status.isOpen || occurrence.status == .submitted) {
            store.occurrences[occurrenceID]?.status = .canceled
            store.occurrences[occurrenceID]?.version += 1
        }
        for i in store.assignments.indices where store.assignments[i].assigneeID == id {
            store.assignments[i].isActive = false
        }
        audit(me.householdID, me.id, "member.remove", id.uuidString)
    }

    // MARK: - Tasks

    public func templates() async throws -> [TaskTemplate] {
        let me = try actor()
        return store.templates.filter { $0.householdID == me.householdID && $0.isActive }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    public func saveTemplate(_ template: TaskTemplate) async throws -> TaskTemplate {
        let me = try actor()
        guard Permissions.canManageTasks(me) else { throw ChoreScoreError.forbidden("Only admins can create or edit tasks.") }
        var template = template
        template.householdID = me.householdID
        template.title = template.title.trimmingCharacters(in: .whitespacesAndNewlines)
        template.checklist = template.checklist.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !template.title.isEmpty, template.title.count <= 80 else { throw ChoreScoreError.validation("Give the task a short title.") }
        try Self.validatePoints(template.defaultPoints)
        if let index = store.templates.firstIndex(where: { $0.id == template.id }) {
            guard store.templates[index].householdID == me.householdID else { throw ChoreScoreError.notFound }
            store.templates[index] = template
        } else {
            store.templates.append(template)
        }
        audit(me.householdID, me.id, "task_template.save", template.id.uuidString)
        return template
    }

    public func assignTask(templateID: UUID, assigneeID: UUID, recurrence: Recurrence, startDate: Date,
                           pointsOverride: Int?) async throws -> TaskAssignment {
        let me = try actor()
        guard Permissions.canManageTasks(me) else { throw ChoreScoreError.forbidden("Only admins can assign tasks.") }
        guard store.templates.contains(where: { $0.id == templateID && $0.householdID == me.householdID && $0.isActive }) else {
            throw ChoreScoreError.notFound
        }
        guard store.members.contains(where: { $0.id == assigneeID && $0.householdID == me.householdID && $0.isActive }) else {
            throw ChoreScoreError.notFound
        }
        if let pointsOverride { try Self.validatePoints(pointsOverride) }
        let assignment = TaskAssignment(id: UUID(), householdID: me.householdID, templateID: templateID, assigneeID: assigneeID,
                                        recurrence: recurrence, startDate: startDate, endDate: nil,
                                        pointsOverride: pointsOverride, isActive: true)
        store.assignments.append(assignment)
        let home = try currentHousehold()
        let calendar = Self.calendar(for: home)
        materialize(assignment, from: calendar.startOfDay(for: startDate), to: calendar.startOfDay(for: startDate), calendar: calendar)
        if let assignee = store.members.first(where: { $0.id == assigneeID }), assignee.id != me.id {
            notify(assignee.id, "You have a new task on the board.")
        }
        audit(me.householdID, me.id, "task.assign", assignment.id.uuidString)
        return assignment
    }

    public func occurrences(from: Date, to: Date) async throws -> [TaskOccurrence] {
        let me = try actor()
        let home = try currentHousehold()
        let calendar = Self.calendar(for: home)
        let start = calendar.startOfDay(for: from)
        let end = calendar.startOfDay(for: to)
        for assignment in store.assignments where assignment.householdID == home.id && assignment.isActive {
            materialize(assignment, from: start, to: end, calendar: calendar)
        }
        return store.occurrences.values
            .filter { $0.householdID == home.id }
            .filter { me.role.isAdmin || $0.assigneeID == me.id }
            .filter { occurrence in
                // Always include anything waiting on someone, plus everything due in the window.
                occurrence.status == .submitted || occurrence.status == .returned
                    || (occurrence.dueAt >= start && calendar.startOfDay(for: occurrence.dueAt) <= end)
            }
            .sorted { ($0.dueAt, $0.title) < ($1.dueAt, $1.title) }
    }

    public func occurrence(id: UUID) async throws -> TaskOccurrence {
        let me = try actor()
        return try visibleOccurrence(id, for: me)
    }

    public func submitTask(occurrenceID: UUID, expectedVersion: Int, checklist: [ChecklistItem], note: String?,
                           idempotencyKey: String) async throws -> TaskOccurrence {
        let me = try actor()
        let requestHash = "\(occurrenceID)|\(expectedVersion)|\(checklist.map(\.done))|\(note ?? "")"
        if let previous = try replay(me, "submit_task", idempotencyKey, requestHash) {
            return try visibleOccurrence(previous, for: me)
        }
        var occurrence = try visibleOccurrence(occurrenceID, for: me)
        guard Permissions.canSubmit(me, occurrence: occurrence) else { throw ChoreScoreError.forbidden("Only the assigned member can submit this task.") }
        guard occurrence.status.isOpen else { throw ChoreScoreError.conflict("This task can't be submitted right now. It's \(occurrence.status.title.lowercased()).") }
        guard occurrence.version == expectedVersion else { throw ChoreScoreError.conflict("This task changed. Refresh and try again.") }
        let trimmedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedNote, trimmedNote.count > 280 { throw ChoreScoreError.validation("Keep the note under 280 characters.") }
        guard checklist.map(\.id) == occurrence.checklist.map(\.id) else { throw ChoreScoreError.validation("The checklist doesn't match this task.") }
        guard checklist.allSatisfy(\.done) else { throw ChoreScoreError.validation("Finish the checklist before submitting.") }

        occurrence.checklist = checklist
        occurrence.note = (trimmedNote?.isEmpty ?? true) ? nil : trimmedNote
        occurrence.status = .submitted
        occurrence.submittedAt = now()
        occurrence.returnReason = nil
        occurrence.version += 1
        occurrence.history.append(TaskHistoryEntry(id: UUID(), at: now(), actorID: me.id, status: .submitted, message: occurrence.note))

        if occurrence.approvalPolicy == .autoApprove {
            occurrence = try approve(occurrence, reviewer: me, automatic: true)
        } else {
            store.occurrences[occurrence.id] = occurrence
            for reviewer in reviewers(for: occurrence) { notify(reviewer.id, "A task is ready for review.") }
        }
        remember(me, "submit_task", idempotencyKey, requestHash, occurrence.id)
        return occurrence
    }

    public func reviewTask(occurrenceID: UUID, decision: ReviewDecision, expectedVersion: Int,
                           idempotencyKey: String) async throws -> TaskOccurrence {
        let me = try actor()
        let requestHash = "\(occurrenceID)|\(expectedVersion)|\(decision)"
        if let previous = try replay(me, "review_task", idempotencyKey, requestHash) {
            return try visibleOccurrence(previous, for: me)
        }
        let home = try currentHousehold()
        let occurrence = try visibleOccurrence(occurrenceID, for: me)
        guard Permissions.canReview(me, assigneeID: occurrence.assigneeID, household: home) else {
            throw ChoreScoreError.forbidden(me.id == occurrence.assigneeID ? "Someone else needs to approve your task." : "You can't review this task.")
        }
        guard occurrence.status == .submitted else { throw ChoreScoreError.conflict("This task was already reviewed.") }
        guard occurrence.version == expectedVersion else { throw ChoreScoreError.conflict("This task changed. Refresh and try again.") }

        let result: TaskOccurrence
        switch decision {
        case .approve:
            result = try approve(occurrence, reviewer: me, automatic: false)
        case .returnTask(let reason):
            let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= 280 else { throw ChoreScoreError.validation("Add a short, helpful reason.") }
            var returned = occurrence
            returned.status = .returned
            returned.returnReason = trimmed
            returned.reviewedAt = now()
            returned.reviewerID = me.id
            returned.checklist = returned.checklist.map { ChecklistItem(id: $0.id, title: $0.title, done: false) }
            returned.version += 1
            returned.history.append(TaskHistoryEntry(id: UUID(), at: now(), actorID: me.id, status: .returned, message: trimmed))
            store.occurrences[returned.id] = returned
            notify(returned.assigneeID, BrandCopy.returned)
            audit(home.id, me.id, "task.return", returned.id.uuidString)
            result = returned
        }
        remember(me, "review_task", idempotencyKey, requestHash, result.id)
        return result
    }

    public func cancelTask(occurrenceID: UUID, expectedVersion: Int) async throws -> TaskOccurrence {
        let me = try actor()
        guard Permissions.canManageTasks(me) else { throw ChoreScoreError.forbidden("Only admins can cancel tasks.") }
        var occurrence = try visibleOccurrence(occurrenceID, for: me)
        guard occurrence.status.isOpen else { throw ChoreScoreError.conflict("Only open tasks can be canceled.") }
        guard occurrence.version == expectedVersion else { throw ChoreScoreError.conflict("This task changed. Refresh and try again.") }
        occurrence.status = .canceled
        occurrence.version += 1
        occurrence.history.append(TaskHistoryEntry(id: UUID(), at: now(), actorID: me.id, status: .canceled, message: nil))
        store.occurrences[occurrence.id] = occurrence
        audit(me.householdID, me.id, "task.cancel", occurrence.id.uuidString)
        return occurrence
    }

    // MARK: - Wallet

    public func walletSummary(memberID: UUID) async throws -> WalletSummary {
        let me = try actor()
        let member = try householdMember(memberID, for: me)
        guard Permissions.canViewWallet(me, of: member) else { throw ChoreScoreError.forbidden("You can only see your own wallet.") }
        return summary(for: member.id)
    }

    public func ledger(memberID: UUID) async throws -> [PointEvent] {
        let me = try actor()
        let member = try householdMember(memberID, for: me)
        guard Permissions.canViewWallet(me, of: member) else { throw ChoreScoreError.forbidden("You can only see your own wallet.") }
        return store.events.filter { $0.memberID == member.id }.sorted { $0.createdAt > $1.createdAt }
    }

    public func adjustPoints(memberID: UUID, delta: Int, reason: String, idempotencyKey: String) async throws -> WalletSummary {
        let me = try actor()
        let requestHash = "\(memberID)|\(delta)|\(reason)"
        if try replay(me, "adjust_points", idempotencyKey, requestHash) != nil { return summary(for: memberID) }
        guard Permissions.canAdjustPoints(me) else { throw ChoreScoreError.forbidden("Only admins can adjust points.") }
        let member = try householdMember(memberID, for: me)
        guard delta != 0, abs(delta) <= 10_000 else { throw ChoreScoreError.validation("Adjustments must be between 1 and 10,000 points.") }
        let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ChoreScoreError.validation("Add a reason for the adjustment.") }
        let current = summary(for: member.id)
        // Deny adjustments that would invalidate active reservations.
        guard current.available + delta >= 0 else { throw ChoreScoreError.insufficientPoints(available: current.available, needed: -delta) }
        let eventID = UUID()
        append(PointEvent(id: eventID, householdID: member.householdID, memberID: member.id, type: .adjustment, postedDelta: delta,
                          reservedDelta: 0, sourceID: "adjust:\(eventID)", actorID: me.id, createdAt: now(), memo: trimmed))
        audit(me.householdID, me.id, "points.adjust", member.id.uuidString)
        remember(me, "adjust_points", idempotencyKey, requestHash, eventID)
        return summary(for: member.id)
    }

    // MARK: - Rewards

    public func rewards() async throws -> [Reward] {
        let me = try actor()
        let home = try currentHousehold()
        return store.rewards
            .filter { $0.householdID == me.householdID && $0.isActive }
            .filter { $0.pack == nil || home.enabledPacks.contains($0.pack!) }
            .filter { me.role.isAdmin || $0.isEligible(me) }
            .sorted { $0.cost < $1.cost }
    }

    public func saveReward(_ reward: Reward) async throws -> Reward {
        let me = try actor()
        guard Permissions.canManageRewards(me) else { throw ChoreScoreError.forbidden("Only admins can create or edit rewards.") }
        var reward = reward
        reward.householdID = me.householdID
        reward.name = reward.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reward.name.isEmpty, reward.name.count <= 80 else { throw ChoreScoreError.validation("Give the reward a short name.") }
        guard (1...100_000).contains(reward.cost) else { throw ChoreScoreError.validation("Cost must be between 1 and 100,000 points.") }
        if let quantity = reward.quantityRemaining, quantity < 0 { throw ChoreScoreError.validation("Quantity can't be negative.") }
        if let pack = reward.pack {
            let home = try currentHousehold()
            guard pack.allowedModes.contains(home.mode), home.enabledPacks.contains(pack) else {
                throw ChoreScoreError.forbidden("That reward pack isn't available on this board.")
            }
            reward.adultsOnly = true
        }
        if let offeredBy = reward.offeredByMemberID {
            guard store.members.contains(where: { $0.id == offeredBy && $0.householdID == me.householdID && !$0.isChild }) else {
                throw ChoreScoreError.validation("Only an adult on this board can offer a partner reward.")
            }
        }
        if let index = store.rewards.firstIndex(where: { $0.id == reward.id }) {
            guard store.rewards[index].householdID == me.householdID else { throw ChoreScoreError.notFound }
            reward.version = store.rewards[index].version + 1
            store.rewards[index] = reward
        } else {
            reward.version = 1
            store.rewards.append(reward)
        }
        audit(me.householdID, me.id, "reward.save", reward.id.uuidString)
        return reward
    }

    public func redemptions() async throws -> [Redemption] {
        let me = try actor()
        return store.redemptions
            .filter { $0.householdID == me.householdID }
            .filter { me.role.isAdmin || $0.memberID == me.id }
            .sorted { $0.requestedAt > $1.requestedAt }
    }

    public func requestRedemption(rewardID: UUID, expectedCost: Int, idempotencyKey: String) async throws -> Redemption {
        let me = try actor()
        let requestHash = "\(rewardID)|\(expectedCost)"
        if let previous = try replay(me, "request_redemption", idempotencyKey, requestHash) { return try visibleRedemption(previous, for: me) }
        guard let rewardIndex = store.rewards.firstIndex(where: { $0.id == rewardID && $0.householdID == me.householdID }) else {
            throw ChoreScoreError.notFound
        }
        let reward = store.rewards[rewardIndex]
        if let pack = reward.pack, try !currentHousehold().enabledPacks.contains(pack) { throw ChoreScoreError.notFound }
        guard Permissions.canRequest(me, reward: reward) else { throw ChoreScoreError.forbidden("This reward isn't available to you.") }
        guard reward.cost == expectedCost else { throw ChoreScoreError.conflict("The cost of this reward changed to \(reward.cost) points.") }
        if let quantity = reward.quantityRemaining, quantity <= 0 { throw ChoreScoreError.conflict("This reward is all claimed for now.") }
        let wallet = summary(for: me.id)
        guard wallet.available >= reward.cost else { throw ChoreScoreError.insufficientPoints(available: wallet.available, needed: reward.cost) }

        let redemption = Redemption(id: UUID(), householdID: me.householdID, rewardID: reward.id, memberID: me.id, rewardName: reward.name,
                                    costSnapshot: reward.cost, status: .requested, requestedAt: now(), decidedAt: nil, deciderID: nil,
                                    decisionNote: nil, fulfilledAt: nil, version: 1)
        if let quantity = reward.quantityRemaining { store.rewards[rewardIndex].quantityRemaining = quantity - 1 }
        append(PointEvent(id: UUID(), householdID: me.householdID, memberID: me.id, type: .reserve, postedDelta: 0,
                          reservedDelta: reward.cost, sourceID: "reserve:\(redemption.id)", actorID: me.id, createdAt: now(), memo: reward.name))
        store.redemptions.append(redemption)
        let home = try currentHousehold()
        for reviewer in store.members where reviewer.isActive && Permissions.canReview(reviewer, assigneeID: me.id, household: home) && reviewer.id != me.id {
            notify(reviewer.id, "A reward request is waiting for you.")
        }
        audit(me.householdID, me.id, "redemption.request", redemption.id.uuidString)
        remember(me, "request_redemption", idempotencyKey, requestHash, redemption.id)
        return redemption
    }

    public func reviewRedemption(id: UUID, approve: Bool, note: String?, expectedVersion: Int,
                                 idempotencyKey: String) async throws -> Redemption {
        let me = try actor()
        let requestHash = "\(id)|\(approve)|\(expectedVersion)|\(note ?? "")"
        if let previous = try replay(me, "review_redemption", idempotencyKey, requestHash) { return try visibleRedemption(previous, for: me) }
        let home = try currentHousehold()
        var redemption = try visibleRedemption(id, for: me)
        guard Permissions.canReviewRedemption(me, redemption: redemption, household: home) else {
            throw ChoreScoreError.forbidden("You can't review this request.")
        }
        guard redemption.status == .requested else { throw ChoreScoreError.conflict("This request was already decided.") }
        guard redemption.version == expectedVersion else { throw ChoreScoreError.conflict("This request changed. Refresh and try again.") }

        if approve {
            append(PointEvent(id: UUID(), householdID: home.id, memberID: redemption.memberID, type: .redeem,
                              postedDelta: -redemption.costSnapshot, reservedDelta: -redemption.costSnapshot,
                              sourceID: "redeem:\(redemption.id)", actorID: me.id, createdAt: now(), memo: redemption.rewardName))
            redemption.status = .approved
            notify(redemption.memberID, BrandCopy.rewardUnlocked)
        } else {
            releaseReservation(redemption, actor: me)
            redemption.status = .declined
            notify(redemption.memberID, "Your reward request was declined. Your points are back.")
        }
        redemption.decidedAt = now()
        redemption.deciderID = me.id
        redemption.decisionNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        redemption.version += 1
        save(redemption)
        audit(home.id, me.id, approve ? "redemption.approve" : "redemption.decline", redemption.id.uuidString)
        remember(me, "review_redemption", idempotencyKey, requestHash, redemption.id)
        return redemption
    }

    public func cancelRedemption(id: UUID, expectedVersion: Int, idempotencyKey: String) async throws -> Redemption {
        let me = try actor()
        let requestHash = "\(id)|\(expectedVersion)"
        if let previous = try replay(me, "cancel_redemption", idempotencyKey, requestHash) { return try visibleRedemption(previous, for: me) }
        var redemption = try visibleRedemption(id, for: me)
        guard redemption.memberID == me.id || me.role.isAdmin else { throw ChoreScoreError.forbidden("You can't cancel this request.") }
        guard redemption.status == .requested else { throw ChoreScoreError.conflict("Only pending requests can be canceled.") }
        guard redemption.version == expectedVersion else { throw ChoreScoreError.conflict("This request changed. Refresh and try again.") }
        releaseReservation(redemption, actor: me)
        redemption.status = .canceled
        redemption.decidedAt = now()
        redemption.deciderID = me.id
        redemption.version += 1
        save(redemption)
        audit(me.householdID, me.id, "redemption.cancel", redemption.id.uuidString)
        remember(me, "cancel_redemption", idempotencyKey, requestHash, redemption.id)
        return redemption
    }

    public func fulfillRedemption(id: UUID, expectedVersion: Int, idempotencyKey: String) async throws -> Redemption {
        let me = try actor()
        let requestHash = "\(id)|\(expectedVersion)"
        if let previous = try replay(me, "fulfill_redemption", idempotencyKey, requestHash) { return try visibleRedemption(previous, for: me) }
        let home = try currentHousehold()
        var redemption = try visibleRedemption(id, for: me)
        guard Permissions.canReviewRedemption(me, redemption: redemption, household: home) else {
            throw ChoreScoreError.forbidden("You can't mark this reward fulfilled.")
        }
        guard redemption.status == .approved else { throw ChoreScoreError.conflict("Only approved rewards can be marked fulfilled.") }
        guard redemption.version == expectedVersion else { throw ChoreScoreError.conflict("This request changed. Refresh and try again.") }
        redemption.status = .fulfilled
        redemption.fulfilledAt = now()
        redemption.version += 1
        save(redemption)
        notify(redemption.memberID, BrandCopy.fulfilled)
        audit(home.id, me.id, "redemption.fulfill", redemption.id.uuidString)
        remember(me, "fulfill_redemption", idempotencyKey, requestHash, redemption.id)
        return redemption
    }

    public func refundRedemption(id: UUID, reason: String, expectedVersion: Int, idempotencyKey: String) async throws -> Redemption {
        let me = try actor()
        let requestHash = "\(id)|\(expectedVersion)|\(reason)"
        if let previous = try replay(me, "refund_redemption", idempotencyKey, requestHash) { return try visibleRedemption(previous, for: me) }
        guard Permissions.canAdjustPoints(me) else { throw ChoreScoreError.forbidden("Only admins can refund rewards.") }
        var redemption = try visibleRedemption(id, for: me)
        guard redemption.status == .approved || redemption.status == .fulfilled else {
            throw ChoreScoreError.conflict("Only approved rewards can be refunded.")
        }
        guard redemption.version == expectedVersion else { throw ChoreScoreError.conflict("This request changed. Refresh and try again.") }
        let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ChoreScoreError.validation("Add a reason for the refund.") }
        append(PointEvent(id: UUID(), householdID: redemption.householdID, memberID: redemption.memberID, type: .refund,
                          postedDelta: redemption.costSnapshot, reservedDelta: 0, sourceID: "refund:\(redemption.id)",
                          actorID: me.id, createdAt: now(), memo: trimmed))
        redemption.status = .refunded
        redemption.version += 1
        save(redemption)
        notify(redemption.memberID, "Your reward was refunded. Your points are back.")
        audit(me.householdID, me.id, "redemption.refund", redemption.id.uuidString)
        remember(me, "refund_redemption", idempotencyKey, requestHash, redemption.id)
        return redemption
    }

    // MARK: - Inbox, audit, account

    public func inbox() async throws -> [InboxItem] {
        let me = try actor()
        return store.inbox.filter { $0.memberID == me.id }.sorted { $0.createdAt > $1.createdAt }
    }

    public func markInboxRead() async throws {
        let me = try actor()
        for index in store.inbox.indices where store.inbox[index].memberID == me.id && store.inbox[index].readAt == nil {
            store.inbox[index].readAt = now()
        }
    }

    public func auditLog() async throws -> [AuditEvent] {
        let me = try actor()
        guard me.role.isAdmin else { throw ChoreScoreError.forbidden("Only admins can view the audit trail.") }
        return store.audit.filter { $0.householdID == me.householdID }.sorted { $0.at > $1.at }
    }

    public func deleteAccount() async throws {
        let me = try actor()
        if me.role == .owner {
            // Demo behavior: deleting the owner closes the board for everyone. Production follows the reviewed
            // retention and anonymization rules (blueprint section 22) and requires ownership transfer first
            // when other adults remain.
            for index in store.members.indices where store.members[index].householdID == me.householdID {
                store.members[index].isActive = false
            }
        } else if let index = store.members.firstIndex(where: { $0.id == me.id }) {
            store.members[index].isActive = false
        }
        audit(me.householdID, me.id, "account.delete", me.id.uuidString)
        sessionMemberID = nil
    }

    // MARK: - Internals

    private func actor() throws -> Member {
        guard let id = sessionMemberID, let member = store.members.first(where: { $0.id == id && $0.isActive }) else {
            sessionMemberID = nil
            throw ChoreScoreError.unauthenticated
        }
        return member
    }

    private func currentHousehold() throws -> Household {
        let me = try actor()
        guard let household = store.households.first(where: { $0.id == me.householdID }) else { throw ChoreScoreError.notFound }
        return household
    }

    private func householdMember(_ id: UUID, for me: Member) throws -> Member {
        guard let member = store.members.first(where: { $0.id == id && $0.householdID == me.householdID }) else {
            throw ChoreScoreError.notFound
        }
        return member
    }

    /// Cross-household and not-permitted IDs look identical to missing ones, so nothing leaks.
    private func visibleOccurrence(_ id: UUID, for me: Member) throws -> TaskOccurrence {
        guard let occurrence = store.occurrences[id], occurrence.householdID == me.householdID,
              me.role.isAdmin || occurrence.assigneeID == me.id else {
            throw ChoreScoreError.notFound
        }
        return occurrence
    }

    private func visibleRedemption(_ id: UUID, for me: Member) throws -> Redemption {
        guard let redemption = store.redemptions.first(where: { $0.id == id }), redemption.householdID == me.householdID,
              me.role.isAdmin || redemption.memberID == me.id else {
            throw ChoreScoreError.notFound
        }
        return redemption
    }

    private func approve(_ occurrence: TaskOccurrence, reviewer: Member, automatic: Bool) throws -> TaskOccurrence {
        var approved = occurrence
        let sourceID = "award:\(occurrence.id)"
        // Unique-source backstop: an occurrence can only ever be awarded once.
        guard !store.events.contains(where: { $0.sourceID == sourceID }) else { throw ChoreScoreError.conflict("This task was already approved.") }
        approved.status = .approved
        approved.reviewedAt = now()
        approved.reviewerID = reviewer.id
        approved.version += 1
        approved.history.append(TaskHistoryEntry(id: UUID(), at: now(), actorID: reviewer.id, status: .approved,
                                                 message: automatic ? "Approved automatically" : nil))
        append(PointEvent(id: UUID(), householdID: approved.householdID, memberID: approved.assigneeID, type: .taskAward,
                          postedDelta: approved.points, reservedDelta: 0, sourceID: sourceID, actorID: reviewer.id,
                          createdAt: now(), memo: approved.title))
        store.occurrences[approved.id] = approved
        notify(approved.assigneeID, BrandCopy.approved)
        audit(approved.householdID, reviewer.id, automatic ? "task.auto_approve" : "task.approve", approved.id.uuidString)
        return approved
    }

    private func releaseReservation(_ redemption: Redemption, actor: Member) {
        append(PointEvent(id: UUID(), householdID: redemption.householdID, memberID: redemption.memberID, type: .release,
                          postedDelta: 0, reservedDelta: -redemption.costSnapshot, sourceID: "release:\(redemption.id)",
                          actorID: actor.id, createdAt: now(), memo: redemption.rewardName))
        if let index = store.rewards.firstIndex(where: { $0.id == redemption.rewardID }), let quantity = store.rewards[index].quantityRemaining {
            store.rewards[index].quantityRemaining = quantity + 1
        }
    }

    private func save(_ redemption: Redemption) {
        if let index = store.redemptions.firstIndex(where: { $0.id == redemption.id }) {
            store.redemptions[index] = redemption
        }
    }

    /// Appends a ledger event after checking invariants. Never edits or deletes existing events.
    private func append(_ event: PointEvent) {
        precondition(!store.events.contains(where: { $0.sourceID == event.sourceID }), "Duplicate ledger source \(event.sourceID)")
        store.events.append(event)
        let check = summary(for: event.memberID)
        precondition(check.reserved >= 0 && check.available >= 0, "Ledger invariant violated for \(event.memberID)")
    }

    private func summary(for memberID: UUID) -> WalletSummary {
        let events = store.events.filter { $0.memberID == memberID }
        let weekAgo = now().addingTimeInterval(-7 * 86_400)
        let posted = events.reduce(0) { $0 + $1.postedDelta }
        let reserved = events.reduce(0) { $0 + $1.reservedDelta }
        let lifetime = events.filter { $0.type.isEarning }.reduce(0) { $0 + $1.postedDelta }
        let week = events.filter { $0.type.isEarning && $0.createdAt >= weekAgo }.reduce(0) { $0 + $1.postedDelta }
        let pending = store.occurrences.values.filter { $0.assigneeID == memberID && $0.status == .submitted }.reduce(0) { $0 + $1.points }
        return WalletSummary(posted: posted, reserved: reserved, pending: pending, lifetimeEarned: lifetime, earnedThisWeek: week)
    }

    private func reviewers(for occurrence: TaskOccurrence) -> [Member] {
        guard let home = store.households.first(where: { $0.id == occurrence.householdID }) else { return [] }
        return store.members.filter {
            $0.isActive && $0.householdID == home.id && $0.id != occurrence.assigneeID
                && Permissions.canReview($0, assigneeID: occurrence.assigneeID, household: home)
        }
    }

    /// Creates occurrences for each local date in [from, to] that the assignment's schedule covers.
    /// Keys are unique per assignment and local date, so repeated calls never duplicate.
    private func materialize(_ assignment: TaskAssignment, from: Date, to: Date, calendar: Calendar) {
        guard let template = store.templates.first(where: { $0.id == assignment.templateID }) else { return }
        let seriesStart = calendar.startOfDay(for: assignment.startDate)
        var day = max(from, seriesStart)
        var guardCount = 0
        while day <= to && guardCount < 400 {
            guardCount += 1
            defer { day = calendar.date(byAdding: .day, value: 1, to: day) ?? to.addingTimeInterval(1) }
            if let end = assignment.endDate, day > calendar.startOfDay(for: end) { break }
            switch assignment.recurrence {
            case .once:
                guard day == seriesStart else { continue }
            case .daily:
                break
            case .weekly:
                guard calendar.component(.weekday, from: day) == calendar.component(.weekday, from: seriesStart) else { continue }
            }
            let key = "\(assignment.id.uuidString)|\(Self.localDateKey(day, calendar: calendar))"
            guard store.occurrenceKeys[key] == nil else { continue }
            let nextDay = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
            let occurrence = TaskOccurrence(
                id: UUID(), householdID: assignment.householdID, assignmentID: assignment.id, occurrenceKey: key,
                title: template.title, details: template.details, category: template.category,
                points: assignment.pointsOverride ?? template.defaultPoints, approvalPolicy: template.approvalPolicy,
                assigneeID: assignment.assigneeID, dueAt: nextDay.addingTimeInterval(-60), status: .assigned,
                checklist: template.checklist.enumerated().map { ChecklistItem(id: $0.offset, title: $0.element, done: false) },
                note: nil, returnReason: nil, submittedAt: nil, reviewedAt: nil, reviewerID: nil, version: 1, history: [])
            store.occurrences[occurrence.id] = occurrence
            store.occurrenceKeys[key] = occurrence.id
        }
    }

    private func replay(_ me: Member, _ operation: String, _ key: String, _ requestHash: String) throws -> UUID? {
        guard !key.isEmpty else { throw ChoreScoreError.validation("Missing request key.") }
        guard let previous = idempotency["\(me.id)|\(operation)|\(key)"] else { return nil }
        guard previous.hash == requestHash else { throw ChoreScoreError.validation("This request key was already used for a different request.") }
        return previous.resultID
    }

    private func remember(_ me: Member, _ operation: String, _ key: String, _ requestHash: String, _ resultID: UUID) {
        idempotency["\(me.id)|\(operation)|\(key)"] = (requestHash, resultID)
    }

    private func notify(_ memberID: UUID, _ message: String) {
        store.inbox.append(InboxItem(id: UUID(), memberID: memberID, message: message, createdAt: now(), readAt: nil))
    }

    private func audit(_ householdID: UUID, _ actorID: UUID, _ action: String, _ entityID: String) {
        store.audit.append(AuditEvent(id: UUID(), householdID: householdID, actorID: actorID, action: action, entityID: entityID, at: now()))
    }

    static func calendar(for household: Household) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: household.timeZoneID) ?? .current
        return calendar
    }

    static func localDateKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func validatePoints(_ points: Int) throws {
        guard (1...5_000).contains(points) else { throw ChoreScoreError.validation("Points must be between 1 and 5,000.") }
    }

    static func isPlausibleEmail(_ email: String) -> Bool {
        let parts = email.split(separator: "@")
        return parts.count == 2 && parts[1].contains(".") && !email.contains(" ") && email.count <= 254
    }
}
