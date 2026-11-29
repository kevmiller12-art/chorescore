import Foundation
import Observation
import ChoreScoreKit

/// App-wide state. Holds the latest authoritative data from the service and refreshes it after every action.
/// Nothing here edits balances locally: points change on screen only after the service confirms.
@Observable
@MainActor
final class AppModel {
    struct Toast: Identifiable, Equatable {
        let id = UUID()
        let message: String
        let isError: Bool
    }

    enum LoadState: Equatable { case idle, loading, loaded, failed(String) }

    private(set) var service: any ChoreScoreService
    /// The live service, kept so the person can leave the demo and come back to their account.
    private let liveService: (any ChoreScoreService)?
    var isAuthenticated = false
    var isBootstrapping = true

    var me: Member?
    var household: Household?
    var members: [Member] = []
    var tasks: [TaskOccurrence] = []
    var templates: [TaskTemplate] = []
    var rewards: [Reward] = []
    var redemptions: [Redemption] = []
    var wallet: WalletSummary = .zero
    var ledger: [PointEvent] = []
    var inbox: [InboxItem] = []
    var invitations: [Invitation] = []
    var loadState: LoadState = .idle
    var toast: Toast?
    var celebrate = 0

    init(service: any ChoreScoreService) {
        self.service = service
        self.liveService = service.isDemo ? nil : service
    }

    var hasLiveBackend: Bool { liveService != nil }

    // MARK: Derived

    var isSignedIn: Bool { me != nil }
    var isAdmin: Bool { me?.role.isAdmin ?? false }

    func member(_ id: UUID) -> Member? { members.first { $0.id == id } }

    var reviewQueue: [TaskOccurrence] {
        guard let me, let household else { return [] }
        return tasks.filter { $0.status == .submitted && Permissions.canReview(me, assigneeID: $0.assigneeID, household: household) }
    }

    var redemptionQueue: [Redemption] {
        guard let me, let household else { return [] }
        return redemptions.filter {
            ($0.status == .requested || $0.status == .approved) && Permissions.canReviewRedemption(me, redemption: $0, household: household)
        }
    }

    var myTasks: [TaskOccurrence] {
        guard let me else { return [] }
        return tasks.filter { $0.assigneeID == me.id }
    }

    var todayTasks: [TaskOccurrence] {
        let calendar = Calendar.current
        let source = isAdmin ? tasks : myTasks
        return source.filter { calendar.isDateInToday($0.dueAt) || $0.isOverdue || $0.status == .returned }
            .filter { $0.status != .canceled }
    }

    var unreadCount: Int { inbox.filter { $0.readAt == nil }.count }

    var goalReward: Reward? {
        get {
            guard let me, let id = UserDefaults.standard.string(forKey: "goal.\(me.id)").flatMap(UUID.init(uuidString:)) else { return nil }
            return rewards.first { $0.id == id }
        }
    }

    func setGoal(_ reward: Reward?) {
        guard let me else { return }
        UserDefaults.standard.set(reward?.id.uuidString, forKey: "goal.\(me.id)")
        // Touch an observed property so the board updates.
        rewards = rewards
    }

    // MARK: Account

    /// Restores a saved sign-in and the last opened board.
    func bootstrap() async {
        defer { isBootstrapping = false }
        isAuthenticated = await service.isAuthenticated()
        guard isAuthenticated, !service.isDemo else { return }
        if let member = try? await service.currentMember() {
            me = member
            loadState = .loading
            await refresh()
        }
    }

    func sendCode(to email: String) async -> Bool {
        do {
            try await service.sendEmailCode(to: email)
            return true
        } catch {
            show(error)
            return false
        }
    }

    func verify(email: String, code: String) async -> Bool {
        do {
            try await service.verifyEmailCode(email: email, code: code)
            isAuthenticated = true
            return true
        } catch {
            show(error)
            return false
        }
    }

    func pairChild(code: String) async {
        do {
            me = try await service.pairChildDevice(code: code)
            isAuthenticated = true
            loadState = .loading
            await refresh()
            show(BrandCopy.welcome)
        } catch {
            show(error)
        }
    }

    func acceptInvite(code: String, name: String) async -> Bool {
        do {
            me = try await service.acceptInvitation(code: code, displayName: name)
            loadState = .loading
            await refresh()
            show("You're on the board. \(BrandCopy.welcome)")
            return true
        } catch {
            show(error)
            return false
        }
    }

    func useDemo() async {
        await signOut()
        service = InMemoryChoreScoreService.demo()
    }

    func leaveDemo() async {
        guard let liveService else { return }
        await signOut()
        service = liveService
        isAuthenticated = await liveService.isAuthenticated()
    }

    func signOutAccount() async {
        await service.signOutAccount()
        await signOut()
        isAuthenticated = await service.isAuthenticated()
    }

    // MARK: Session

    func signIn(_ memberID: UUID) async {
        do {
            me = try await service.signIn(memberID: memberID)
            loadState = .loading
            await refresh()
        } catch {
            show(error)
        }
    }

    func createBoard(name: String, mode: HouseholdMode, ownerName: String, timeZoneID: String, starter: Bool) async -> Bool {
        do {
            me = try await service.createHousehold(name: name, mode: mode, ownerName: ownerName, timeZoneID: timeZoneID,
                                                   includeStarterTasks: starter)
            loadState = .loading
            await refresh()
            show(BrandCopy.welcome)
            return true
        } catch {
            show(error)
            return false
        }
    }

    func signOut() async {
        await service.signOut()
        me = nil
        household = nil
        tasks = []
        rewards = []
        redemptions = []
        wallet = .zero
        ledger = []
        members = []
        loadState = .idle
    }

    // MARK: Loading

    func refresh() async {
        guard me != nil else { return }
        do {
            let current = try await service.currentMember()
            me = current
            household = try await service.household()
            members = try await service.members()
            let calendar = Calendar.current
            let start = calendar.date(byAdding: .day, value: -7, to: Date()) ?? Date()
            let end = calendar.date(byAdding: .day, value: 14, to: Date()) ?? Date()
            tasks = try await service.occurrences(from: start, to: end)
            templates = try await service.templates()
            rewards = try await service.rewards()
            redemptions = try await service.redemptions()
            wallet = try await service.walletSummary(memberID: current.id)
            ledger = try await service.ledger(memberID: current.id)
            inbox = try await service.inbox()
            invitations = try await service.invitations()
            loadState = .loaded
        } catch ChoreScoreError.unauthenticated {
            await signOut()
        } catch {
            loadState = .failed(error.localizedDescription)
        }
    }

    /// Runs a mutation, shows the confirmed result, then re-fetches authoritative state.
    @discardableResult
    func perform<T>(success: String? = nil, celebrate: Bool = false, _ operation: () async throws -> T) async -> T? {
        do {
            let result = try await operation()
            await refresh()
            if let success { show(success) }
            if celebrate { self.celebrate += 1 }
            return result
        } catch {
            show(error)
            await refresh()
            return nil
        }
    }

    func show(_ message: String) {
        toast = Toast(message: message, isError: false)
    }

    func show(_ error: Error) {
        toast = Toast(message: (error as? LocalizedError)?.errorDescription ?? "Something went wrong. Try again.", isError: true)
    }
}
