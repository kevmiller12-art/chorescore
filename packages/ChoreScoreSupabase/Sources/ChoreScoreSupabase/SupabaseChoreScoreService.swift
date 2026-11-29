import Foundation
import ChoreScoreKit
import Supabase

/// Live implementation of `ChoreScoreService` on Supabase.
///
/// Reads go straight to tables (row level security decides what comes back). Every write calls a database
/// function from supabase/migrations, which checks permissions, versions and idempotency keys and writes the
/// points ledger in one transaction. The app never computes or sends a balance.
public actor SupabaseChoreScoreService: ChoreScoreService {
    private let client: SupabaseClient
    private var membershipID: UUID?
    private let defaults: UserDefaults
    private static let membershipKey = "chorescore.selectedMembership"

    public init(url: URL, anonKey: String, defaults: UserDefaults = .standard) {
        self.client = SupabaseClient(supabaseURL: url, supabaseKey: anonKey)
        self.defaults = defaults
        self.membershipID = defaults.string(forKey: Self.membershipKey).flatMap(UUID.init(uuidString:))
    }

    public nonisolated var isDemo: Bool { false }

    // MARK: - Account

    public func isAuthenticated() async -> Bool {
        (try? await client.auth.session) != nil
    }

    public func sendEmailCode(to email: String) async throws {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmed.contains("@"), trimmed.contains(".") else { throw ChoreScoreError.validation("Enter a valid email address.") }
        do {
            try await client.auth.signInWithOTP(email: trimmed)
        } catch {
            throw map(error, fallback: "We couldn't send a code. Check the address and try again.")
        }
    }

    public func verifyEmailCode(email: String, code: String) async throws {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let digits = code.filter(\.isNumber)
        do {
            try await client.auth.verifyOTP(email: trimmed, token: digits, type: .email)
        } catch {
            throw ChoreScoreError.validation("That code didn't work. Check it, or send a new one.")
        }
    }

    public func pairChildDevice(code: String) async throws -> Member {
        do {
            if (try? await client.auth.session) == nil {
                try await client.auth.signInAnonymously()
            }
            let householdID: UUID = try await client.rpc("redeem_child_pairing_code", params: RPCParams(["p_code": .string(code.filter(\.isNumber))])).execute().value
            return try await selectMyMembership(in: householdID)
        } catch {
            throw map(error)
        }
    }

    public func acceptInvitation(code: String, displayName: String) async throws -> Member {
        do {
            let householdID: UUID = try await client.rpc("accept_invitation", params: RPCParams([
                "p_token": .string(code.trimmingCharacters(in: .whitespacesAndNewlines)),
                "p_display_name": .string(displayName)
            ])).execute().value
            return try await selectMyMembership(in: householdID)
        } catch {
            throw map(error)
        }
    }

    public func createChildPairingCode(childID: UUID) async throws -> String {
        try await call { try await self.client.rpc("create_child_pairing_code", params: RPCParams(["p_child": .uuid(childID)])).execute().value }
    }

    public func signOutAccount() async {
        try? await client.auth.signOut()
        setMembership(nil)
    }

    // MARK: - Session

    /// The boards this account belongs to.
    public func demoProfiles() async -> [DemoProfile] {
        guard let userID = try? await client.auth.session.user.id else { return [] }
        do {
            let memberships: [MembershipRow] = try await client.from("memberships").select()
                .eq("profile_id", value: userID.uuidString.lowercased()).eq("is_active", value: "true").execute().value
            let households: [HouseholdRow] = try await client.from("households").select().execute().value
            return memberships.compactMap { row in
                guard let household = households.first(where: { $0.id == row.householdId }) else { return nil }
                return DemoProfile(member: row.model, householdName: household.name)
            }
        } catch {
            return []
        }
    }

    public func signIn(memberID: UUID) async throws -> Member {
        let userID = try await currentUserID()
        let rows: [MembershipRow] = try await call {
            try await self.client.from("memberships").select().eq("id", value: memberID.uuidString.lowercased()).execute().value
        }
        guard let row = rows.first, row.isActive, row.profileId == userID else { throw ChoreScoreError.notFound }
        setMembership(row.id)
        return row.model
    }

    public func signOut() async {
        setMembership(nil)
    }

    public func currentMember() async throws -> Member {
        try await me()
    }

    public func createHousehold(name: String, mode: HouseholdMode, ownerName: String, timeZoneID: String,
                                includeStarterTasks: Bool) async throws -> Member {
        let householdID: UUID = try await call {
            try await self.client.rpc("create_household", params: RPCParams([
                "p_name": .string(name), "p_mode": .string(mode.rawValue), "p_time_zone": .string(timeZoneID),
                "p_owner_name": .string(ownerName), "p_include_starters": .bool(includeStarterTasks)
            ])).execute().value
        }
        return try await selectMyMembership(in: householdID)
    }

    // MARK: - Household and team

    public func household() async throws -> Household {
        let me = try await me()
        let rows: [HouseholdRow] = try await call {
            try await self.client.from("households").select().eq("id", value: me.householdID.uuidString.lowercased()).execute().value
        }
        guard let row = rows.first else { throw ChoreScoreError.notFound }
        return row.model
    }

    public func updateApprovalSettings(adultsCanApprove: Bool, selfApprovalAllowed: Bool) async throws -> Household {
        let me = try await me()
        try await callVoid {
            try await self.client.rpc("update_approval_settings", params: RPCParams([
                "p_household": .uuid(me.householdID), "p_adults_can_approve": .bool(adultsCanApprove),
                "p_self_approval_allowed": .bool(selfApprovalAllowed)
            ])).execute()
        }
        return try await household()
    }

    public func members() async throws -> [Member] {
        let me = try await me()
        let rows: [MembershipRow] = try await call {
            try await self.client.from("memberships").select()
                .eq("household_id", value: me.householdID.uuidString.lowercased()).eq("is_active", value: "true")
                .order("created_at").execute().value
        }
        return rows.map(\.model)
    }

    public func invitations() async throws -> [Invitation] {
        let me = try await me()
        guard me.role.isAdmin else { return [] }
        let rows: [InvitationRow] = try await call {
            try await self.client.from("invitations").select()
                .eq("household_id", value: me.householdID.uuidString.lowercased())
                .order("created_at", ascending: false).execute().value
        }
        return rows.filter { $0.acceptedAt == nil && $0.revokedAt == nil }.map(\.model)
    }

    public func inviteAdult(email: String, role: MemberRole) async throws -> Invitation {
        let me = try await me()
        let token: String = try await call {
            try await self.client.rpc("create_invitation", params: RPCParams([
                "p_household": .uuid(me.householdID), "p_email": .string(email), "p_role": .string(role.rawValue)
            ])).execute().value
        }
        let normalized = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var invitation = try await invitations().first { $0.email == normalized }
            ?? Invitation(id: UUID(), householdID: me.householdID, email: normalized, role: role, createdAt: Date(),
                          expiresAt: Date().addingTimeInterval(7 * 86_400), revoked: false)
        invitation.shareCode = token
        return invitation
    }

    public func revokeInvitation(id: UUID) async throws {
        try await callVoid {
            try await self.client.rpc("revoke_invitation", params: RPCParams(["p_invitation": .uuid(id)])).execute()
        }
    }

    public func addChildProfile(displayName: String, ageBand: AgeBand, guardianConsent: Bool) async throws -> Member {
        let me = try await me()
        let childID: UUID = try await call {
            try await self.client.rpc("add_child_profile", params: RPCParams([
                "p_household": .uuid(me.householdID), "p_display_name": .string(displayName),
                "p_age_band": .string(ageBand.wireValue), "p_guardian_consent": .bool(guardianConsent)
            ])).execute().value
        }
        guard let child = try await members().first(where: { $0.id == childID }) else { throw ChoreScoreError.notFound }
        return child
    }

    public func removeMember(id: UUID) async throws {
        try await callVoid {
            try await self.client.rpc("remove_member", params: RPCParams(["p_member": .uuid(id)])).execute()
        }
    }

    // MARK: - Tasks

    public func templates() async throws -> [TaskTemplate] {
        let me = try await me()
        let rows: [TemplateRow] = try await call {
            try await self.client.from("task_templates").select()
                .eq("household_id", value: me.householdID.uuidString.lowercased()).eq("is_active", value: "true")
                .order("title").execute().value
        }
        return rows.map(\.model)
    }

    public func saveTemplate(_ template: TaskTemplate) async throws -> TaskTemplate {
        let me = try await me()
        let exists = try await templates().contains { $0.id == template.id }
        let id: UUID = try await call {
            try await self.client.rpc("save_task_template", params: RPCParams([
                "p_household": .uuid(me.householdID), "p_id": .uuid(exists ? template.id : nil),
                "p_title": .string(template.title), "p_details": .string(template.details),
                "p_category": .string(template.category.rawValue), "p_points": .int(template.defaultPoints),
                "p_checklist": .strings(template.checklist), "p_approval_policy": .string(template.approvalPolicy.rawValue)
            ])).execute().value
        }
        var saved = template
        saved.id = id
        saved.householdID = me.householdID
        return saved
    }

    public func assignTask(templateID: UUID, assigneeID: UUID, recurrence: Recurrence, startDate: Date,
                           pointsOverride: Int?) async throws -> TaskAssignment {
        let me = try await me()
        let home = try await household()
        let day = Self.localDate(startDate, timeZoneID: home.timeZoneID)
        let id: UUID = try await call {
            try await self.client.rpc("assign_task", params: RPCParams([
                "p_household": .uuid(me.householdID), "p_template": .uuid(templateID), "p_assignee": .uuid(assigneeID),
                "p_recurrence": .string(recurrence.rawValue), "p_start_date": .string(day), "p_points_override": .int(pointsOverride)
            ])).execute().value
        }
        return TaskAssignment(id: id, householdID: me.householdID, templateID: templateID, assigneeID: assigneeID,
                              recurrence: recurrence, startDate: startDate, endDate: nil, pointsOverride: pointsOverride, isActive: true)
    }

    public func occurrences(from: Date, to: Date) async throws -> [TaskOccurrence] {
        let me = try await me()
        let home = try await household()
        let rows: [OccurrenceRow] = try await call {
            try await self.client.rpc("list_occurrences", params: RPCParams([
                "p_household": .uuid(me.householdID),
                "p_from": .string(Self.localDate(from, timeZoneID: home.timeZoneID)),
                "p_to": .string(Self.localDate(to, timeZoneID: home.timeZoneID))
            ])).execute().value
        }
        return try await withHistory(rows)
    }

    public func occurrence(id: UUID) async throws -> TaskOccurrence {
        _ = try await me()
        let rows: [OccurrenceRow] = try await call {
            try await self.client.from("task_occurrences").select().eq("id", value: id.uuidString.lowercased()).execute().value
        }
        guard let occurrence = try await withHistory(rows).first else { throw ChoreScoreError.notFound }
        return occurrence
    }

    public func submitTask(occurrenceID: UUID, expectedVersion: Int, checklist: [ChecklistItem], note: String?,
                           idempotencyKey: String) async throws -> TaskOccurrence {
        let _: OccurrenceRow = try await call {
            try await self.client.rpc("submit_task", params: RPCParams([
                "p_occurrence": .uuid(occurrenceID), "p_expected_version": .int(expectedVersion),
                "p_checklist_done": .bools(checklist.sorted { $0.id < $1.id }.map(\.done)), "p_note": .string(note),
                "p_idempotency_key": .string(idempotencyKey)
            ])).execute().value
        }
        return try await occurrence(id: occurrenceID)
    }

    public func reviewTask(occurrenceID: UUID, decision: ReviewDecision, expectedVersion: Int,
                           idempotencyKey: String) async throws -> TaskOccurrence {
        let approve: Bool
        let reason: String?
        switch decision {
        case .approve: approve = true; reason = nil
        case .returnTask(let text): approve = false; reason = text
        }
        let _: OccurrenceRow = try await call {
            try await self.client.rpc("review_task", params: RPCParams([
                "p_occurrence": .uuid(occurrenceID), "p_approve": .bool(approve), "p_reason": .string(reason),
                "p_expected_version": .int(expectedVersion), "p_idempotency_key": .string(idempotencyKey)
            ])).execute().value
        }
        return try await occurrence(id: occurrenceID)
    }

    public func cancelTask(occurrenceID: UUID, expectedVersion: Int) async throws -> TaskOccurrence {
        let _: OccurrenceRow = try await call {
            try await self.client.rpc("cancel_task", params: RPCParams([
                "p_occurrence": .uuid(occurrenceID), "p_expected_version": .int(expectedVersion)
            ])).execute().value
        }
        return try await occurrence(id: occurrenceID)
    }

    // MARK: - Wallet

    public func walletSummary(memberID: UUID) async throws -> WalletSummary {
        try await call {
            try await self.client.rpc("wallet_summary", params: RPCParams(["p_member": .uuid(memberID)])).execute().value
        }
    }

    public func ledger(memberID: UUID) async throws -> [PointEvent] {
        let rows: [PointEventRow] = try await call {
            try await self.client.from("point_events").select()
                .eq("member_id", value: memberID.uuidString.lowercased())
                .order("created_at", ascending: false).limit(200).execute().value
        }
        return rows.map(\.model)
    }

    public func adjustPoints(memberID: UUID, delta: Int, reason: String, idempotencyKey: String) async throws -> WalletSummary {
        try await call {
            try await self.client.rpc("adjust_points", params: RPCParams([
                "p_member": .uuid(memberID), "p_delta": .int(delta), "p_reason": .string(reason),
                "p_idempotency_key": .string(idempotencyKey)
            ])).execute().value
        }
    }

    // MARK: - Rewards

    public func rewards() async throws -> [Reward] {
        let me = try await me()
        let rows: [RewardRow] = try await call {
            try await self.client.from("rewards").select()
                .eq("household_id", value: me.householdID.uuidString.lowercased()).eq("is_active", value: "true")
                .order("cost").execute().value
        }
        return rows.map(\.model)
    }

    public func saveReward(_ reward: Reward) async throws -> Reward {
        let me = try await me()
        let exists = try await rewards().contains { $0.id == reward.id }
        let id: UUID = try await call {
            try await self.client.rpc("save_reward", params: RPCParams([
                "p_household": .uuid(me.householdID), "p_id": .uuid(exists ? reward.id : nil),
                "p_name": .string(reward.name), "p_details": .string(reward.details),
                "p_category": .string(reward.category.rawValue), "p_cost": .int(reward.cost),
                "p_eligible_member_ids": .uuids(reward.eligibleMemberIDs), "p_adults_only": .bool(reward.adultsOnly),
                "p_quantity": .int(reward.quantityRemaining), "p_fulfillment_notes": .string(reward.fulfillmentNotes),
                "p_pack": .string(reward.pack?.rawValue), "p_offered_by": .uuid(reward.offeredByMemberID)
            ])).execute().value
        }
        guard let saved = try await rewards().first(where: { $0.id == id }) else { throw ChoreScoreError.notFound }
        return saved
    }

    public func redemptions() async throws -> [Redemption] {
        let me = try await me()
        let rows: [RedemptionRow] = try await call {
            try await self.client.from("redemptions").select()
                .eq("household_id", value: me.householdID.uuidString.lowercased())
                .order("requested_at", ascending: false).limit(200).execute().value
        }
        return rows.map(\.model)
    }

    public func requestRedemption(rewardID: UUID, expectedCost: Int, idempotencyKey: String) async throws -> Redemption {
        let row: RedemptionRow = try await call {
            try await self.client.rpc("request_redemption", params: RPCParams([
                "p_reward": .uuid(rewardID), "p_expected_cost": .int(expectedCost), "p_idempotency_key": .string(idempotencyKey)
            ])).execute().value
        }
        return row.model
    }

    public func reviewRedemption(id: UUID, approve: Bool, note: String?, expectedVersion: Int,
                                 idempotencyKey: String) async throws -> Redemption {
        let row: RedemptionRow = try await call {
            try await self.client.rpc("review_redemption", params: RPCParams([
                "p_redemption": .uuid(id), "p_approve": .bool(approve), "p_note": .string(note),
                "p_expected_version": .int(expectedVersion), "p_idempotency_key": .string(idempotencyKey)
            ])).execute().value
        }
        return row.model
    }

    public func cancelRedemption(id: UUID, expectedVersion: Int, idempotencyKey: String) async throws -> Redemption {
        let row: RedemptionRow = try await call {
            try await self.client.rpc("cancel_redemption", params: RPCParams([
                "p_redemption": .uuid(id), "p_expected_version": .int(expectedVersion), "p_idempotency_key": .string(idempotencyKey)
            ])).execute().value
        }
        return row.model
    }

    public func fulfillRedemption(id: UUID, expectedVersion: Int, idempotencyKey: String) async throws -> Redemption {
        let row: RedemptionRow = try await call {
            try await self.client.rpc("fulfill_redemption", params: RPCParams([
                "p_redemption": .uuid(id), "p_expected_version": .int(expectedVersion), "p_idempotency_key": .string(idempotencyKey)
            ])).execute().value
        }
        return row.model
    }

    public func refundRedemption(id: UUID, reason: String, expectedVersion: Int, idempotencyKey: String) async throws -> Redemption {
        let row: RedemptionRow = try await call {
            try await self.client.rpc("refund_redemption", params: RPCParams([
                "p_redemption": .uuid(id), "p_reason": .string(reason), "p_expected_version": .int(expectedVersion),
                "p_idempotency_key": .string(idempotencyKey)
            ])).execute().value
        }
        return row.model
    }

    // MARK: - Inbox, audit, account

    public func inbox() async throws -> [InboxItem] {
        let me = try await me()
        let rows: [NotificationRow] = try await call {
            try await self.client.from("notifications").select()
                .eq("member_id", value: me.id.uuidString.lowercased())
                .order("created_at", ascending: false).limit(50).execute().value
        }
        return rows.map(\.model)
    }

    public func markInboxRead() async throws {
        try await callVoid { try await self.client.rpc("mark_notifications_read").execute() }
    }

    public func auditLog() async throws -> [AuditEvent] {
        let me = try await me()
        guard me.role.isAdmin else { throw ChoreScoreError.forbidden("Only admins can view the audit trail.") }
        let rows: [AuditRow] = try await call {
            try await self.client.from("audit_events").select()
                .eq("household_id", value: me.householdID.uuidString.lowercased())
                .order("created_at", ascending: false).limit(100).execute().value
        }
        return rows.map(\.model)
    }

    public func deleteAccount() async throws {
        try await callVoid { try await self.client.rpc("leave_all_boards").execute() }
        // TODO before App Store release: call a delete-account edge function (service role) to remove the auth user too.
        await signOutAccount()
    }

    // MARK: - Internals

    private func currentUserID() async throws -> UUID {
        do {
            return try await client.auth.session.user.id
        } catch {
            throw ChoreScoreError.unauthenticated
        }
    }

    private func me() async throws -> Member {
        let userID = try await currentUserID()
        guard let membershipID else { throw ChoreScoreError.unauthenticated }
        let rows: [MembershipRow] = try await call {
            try await self.client.from("memberships").select().eq("id", value: membershipID.uuidString.lowercased()).execute().value
        }
        guard let row = rows.first, row.isActive, row.profileId == userID else {
            setMembership(nil)
            throw ChoreScoreError.unauthenticated
        }
        return row.model
    }

    private func selectMyMembership(in householdID: UUID) async throws -> Member {
        let userID = try await currentUserID()
        let rows: [MembershipRow] = try await call {
            try await self.client.from("memberships").select()
                .eq("household_id", value: householdID.uuidString.lowercased())
                .eq("profile_id", value: userID.uuidString.lowercased()).eq("is_active", value: "true").execute().value
        }
        guard let row = rows.first else { throw ChoreScoreError.notFound }
        setMembership(row.id)
        return row.model
    }

    private func setMembership(_ id: UUID?) {
        membershipID = id
        defaults.set(id?.uuidString, forKey: Self.membershipKey)
    }

    private func withHistory(_ rows: [OccurrenceRow]) async throws -> [TaskOccurrence] {
        guard !rows.isEmpty else { return [] }
        let ids = rows.map { $0.id.uuidString.lowercased() }
        let events: [TaskEventRow] = try await call {
            try await self.client.from("task_events").select().in("occurrence_id", values: ids)
                .order("created_at").execute().value
        }
        let grouped = Dictionary(grouping: events, by: \.occurrenceId)
        return rows.map { $0.model(history: (grouped[$0.id] ?? []).map(\.model)) }
    }

    private func call<T>(_ operation: () async throws -> T) async throws -> T {
        do {
            return try await operation()
        } catch {
            throw map(error)
        }
    }

    private func callVoid(_ operation: () async throws -> some Any) async throws {
        do {
            _ = try await operation()
        } catch {
            throw map(error)
        }
    }

    /// Turns database errors raised as "CODE: message" into `ChoreScoreError`.
    private nonisolated func map(_ error: Error, fallback: String = "Something went wrong. Try again.") -> Error {
        if let known = error as? ChoreScoreError { return known }
        if error is URLError { return ChoreScoreError.validation("You're offline. Check your connection and try again.") }
        let text: String
        if let postgrest = error as? PostgrestError {
            text = postgrest.message
        } else {
            text = (error as NSError).localizedDescription
        }
        if let colon = text.firstIndex(of: ":") {
            let code = String(text[..<colon])
            let message = text[text.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch code {
            case "UNAUTHENTICATED": return ChoreScoreError.unauthenticated
            case "FORBIDDEN": return ChoreScoreError.forbidden(message)
            case "NOT_FOUND": return ChoreScoreError.notFound
            case "VALIDATION": return ChoreScoreError.validation(message)
            case "CONFLICT": return ChoreScoreError.conflict(message)
            case "INSUFFICIENT_POINTS": return ChoreScoreError.validation(message)
            case "EXPIRED": return ChoreScoreError.expired
            case "RATE_LIMITED": return ChoreScoreError.rateLimited
            default: break
            }
        }
        if text.localizedCaseInsensitiveContains("JWT") || text.localizedCaseInsensitiveContains("session") {
            return ChoreScoreError.unauthenticated
        }
        return ChoreScoreError.validation(fallback)
    }

    static func localDate(_ date: Date, timeZoneID: String) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZoneID) ?? .current
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
