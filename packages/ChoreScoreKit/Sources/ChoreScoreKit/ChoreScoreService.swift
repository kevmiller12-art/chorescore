import Foundation

/// The app's single boundary to the backend (blueprint section 23).
///
/// Views and view models talk only to this protocol. `InMemoryChoreScoreService` implements it with demo data today;
/// a Supabase implementation will replace it without changing the screens. The actor is always derived from the
/// signed-in session, never passed by the client.
public protocol ChoreScoreService: Sendable {
    /// True for the in-memory sample data, false for the live backend.
    var isDemo: Bool { get }

    // Account (live backend). The demo throws `validation` for these.
    func isAuthenticated() async -> Bool
    func sendEmailCode(to email: String) async throws
    func verifyEmailCode(email: String, code: String) async throws
    func pairChildDevice(code: String) async throws -> Member
    func acceptInvitation(code: String, displayName: String) async throws -> Member
    func createChildPairingCode(childID: UUID) async throws -> String
    /// Signs out of the account entirely (live) or back to the profile picker (demo).
    func signOutAccount() async

    // Session: the boards (memberships) this account can open, and which one is open.
    func demoProfiles() async -> [DemoProfile]
    func signIn(memberID: UUID) async throws -> Member
    func signOut() async
    func currentMember() async throws -> Member
    func createHousehold(name: String, mode: HouseholdMode, ownerName: String, timeZoneID: String,
                         includeStarterTasks: Bool) async throws -> Member

    // Household and team
    func household() async throws -> Household
    func updateApprovalSettings(adultsCanApprove: Bool, selfApprovalAllowed: Bool) async throws -> Household
    func members() async throws -> [Member]
    func invitations() async throws -> [Invitation]
    func inviteAdult(email: String, role: MemberRole) async throws -> Invitation
    func revokeInvitation(id: UUID) async throws
    func addChildProfile(displayName: String, ageBand: AgeBand, guardianConsent: Bool) async throws -> Member
    func removeMember(id: UUID) async throws

    // Tasks
    func templates() async throws -> [TaskTemplate]
    func saveTemplate(_ template: TaskTemplate) async throws -> TaskTemplate
    func assignTask(templateID: UUID, assigneeID: UUID, recurrence: Recurrence, startDate: Date,
                    pointsOverride: Int?) async throws -> TaskAssignment
    func occurrences(from: Date, to: Date) async throws -> [TaskOccurrence]
    func occurrence(id: UUID) async throws -> TaskOccurrence
    func submitTask(occurrenceID: UUID, expectedVersion: Int, checklist: [ChecklistItem], note: String?,
                    idempotencyKey: String) async throws -> TaskOccurrence
    func reviewTask(occurrenceID: UUID, decision: ReviewDecision, expectedVersion: Int,
                    idempotencyKey: String) async throws -> TaskOccurrence
    func cancelTask(occurrenceID: UUID, expectedVersion: Int) async throws -> TaskOccurrence

    // Wallet
    func walletSummary(memberID: UUID) async throws -> WalletSummary
    func ledger(memberID: UUID) async throws -> [PointEvent]
    func adjustPoints(memberID: UUID, delta: Int, reason: String, idempotencyKey: String) async throws -> WalletSummary

    // Rewards
    func rewards() async throws -> [Reward]
    func saveReward(_ reward: Reward) async throws -> Reward
    func redemptions() async throws -> [Redemption]
    func requestRedemption(rewardID: UUID, expectedCost: Int, idempotencyKey: String) async throws -> Redemption
    func reviewRedemption(id: UUID, approve: Bool, note: String?, expectedVersion: Int,
                          idempotencyKey: String) async throws -> Redemption
    func cancelRedemption(id: UUID, expectedVersion: Int, idempotencyKey: String) async throws -> Redemption
    func fulfillRedemption(id: UUID, expectedVersion: Int, idempotencyKey: String) async throws -> Redemption
    func refundRedemption(id: UUID, reason: String, expectedVersion: Int, idempotencyKey: String) async throws -> Redemption

    // Inbox, audit, account
    func inbox() async throws -> [InboxItem]
    func markInboxRead() async throws
    func auditLog() async throws -> [AuditEvent]
    func deleteAccount() async throws
}

public struct DemoProfile: Identifiable, Hashable, Sendable {
    public var member: Member
    public var householdName: String
    public var id: UUID { member.id }

    public init(member: Member, householdName: String) {
        self.member = member
        self.householdName = householdName
    }
}
