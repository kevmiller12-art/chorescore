import Foundation

// MARK: - Identity and membership (blueprint sections 07 and 21)

/// Opt-in reward packs. Roadmap only: no pack content ships in the MVP.
public enum ContentPack: String, Codable, CaseIterable, Sendable {
    /// Playful, non-explicit partner rewards. Couple boards only, adults only, off by default.
    case couplesAfterDark

    public var allowedModes: [HouseholdMode] {
        switch self {
        case .couplesAfterDark: return [.couple]
        }
    }
}

public enum HouseholdMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case family, couple, individual
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .family: return "Family"
        case .couple: return "Couple"
        case .individual: return "Just me"
        }
    }

    public var blurb: String {
        switch self {
        case .family: return "Parents or guardians manage tasks, approvals and child profiles."
        case .couple: return "Two equal co-admins share tasks and rewards."
        case .individual: return "Your own goals, self-approved points and custom rewards."
        }
    }
}

public enum MemberRole: String, Codable, CaseIterable, Sendable {
    case owner, coAdmin, adult, child

    public var title: String {
        switch self {
        case .owner: return "Owner"
        case .coAdmin: return "Co-admin"
        case .adult: return "Adult"
        case .child: return "Child"
        }
    }

    public var isAdmin: Bool { self == .owner || self == .coAdmin }
}

public enum AgeBand: String, Codable, CaseIterable, Sendable {
    case under8 = "Under 8"
    case age8to12 = "8 to 12"
    case teen = "13 to 17"
}

public struct Household: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var mode: HouseholdMode
    public var timeZoneID: String
    /// Adults (non-admin) may approve others' tasks when the owner delegates it.
    public var adultsCanApprove: Bool
    /// Self-approval of one's own tasks. Defaults to on for individual boards only.
    public var selfApprovalAllowed: Bool
    /// Optional reward packs. All off by default. See docs/ROADMAP.md (couples mode).
    public var enabledPacks: [ContentPack] = []

    public init(id: UUID = UUID(), name: String, mode: HouseholdMode, timeZoneID: String = TimeZone.current.identifier,
                adultsCanApprove: Bool = false, selfApprovalAllowed: Bool? = nil) {
        self.id = id
        self.name = name
        self.mode = mode
        self.timeZoneID = timeZoneID
        self.adultsCanApprove = adultsCanApprove
        self.selfApprovalAllowed = selfApprovalAllowed ?? (mode == .individual)
    }
}

public struct Member: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var householdID: UUID
    public var displayName: String
    public var role: MemberRole
    public var ageBand: AgeBand?
    /// Guardian memberships for managed child profiles.
    public var guardianIDs: [UUID]
    public var consentRecordedAt: Date?
    public var avatarSymbol: String
    public var isActive: Bool

    public init(id: UUID = UUID(), householdID: UUID, displayName: String, role: MemberRole, ageBand: AgeBand? = nil,
                guardianIDs: [UUID] = [], consentRecordedAt: Date? = nil, avatarSymbol: String = "person.fill", isActive: Bool = true) {
        self.id = id
        self.householdID = householdID
        self.displayName = displayName
        self.role = role
        self.ageBand = ageBand
        self.guardianIDs = guardianIDs
        self.consentRecordedAt = consentRecordedAt
        self.avatarSymbol = avatarSymbol
        self.isActive = isActive
    }

    public var isChild: Bool { role == .child }
    public var initials: String { String(displayName.prefix(1)).uppercased() }
}

public struct Invitation: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var householdID: UUID
    public var email: String
    public var role: MemberRole
    public var createdAt: Date
    public var expiresAt: Date
    public var revoked: Bool
    /// The code to share with the invitee. Only returned once, when the invite is created.
    public var shareCode: String? = nil

    public var isExpired: Bool { Date() > expiresAt }

    public init(id: UUID, householdID: UUID, email: String, role: MemberRole, createdAt: Date, expiresAt: Date, revoked: Bool, shareCode: String? = nil) {
        self.id = id
        self.householdID = householdID
        self.email = email
        self.role = role
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.revoked = revoked
        self.shareCode = shareCode
    }
}

// MARK: - Tasks (sections 08 and 09)

public enum TaskCategory: String, Codable, CaseIterable, Sendable, Identifiable {
    case household, cleaning, outdoor, pets, automotive, academics, personal, fitness, homeImprovement, projects, custom
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .household: return "Household"
        case .cleaning: return "Cleaning"
        case .outdoor: return "Outdoor & yard"
        case .pets: return "Pets"
        case .automotive: return "Automotive"
        case .academics: return "Academics"
        case .personal: return "Personal growth"
        case .fitness: return "Fitness & wellness"
        case .homeImprovement: return "Home improvement"
        case .projects: return "Projects"
        case .custom: return "Custom"
        }
    }

    public var symbol: String {
        switch self {
        case .household: return "house"
        case .cleaning: return "sparkles"
        case .outdoor: return "leaf"
        case .pets: return "pawprint"
        case .automotive: return "car"
        case .academics: return "book"
        case .personal: return "brain.head.profile"
        case .fitness: return "figure.run"
        case .homeImprovement: return "hammer"
        case .projects: return "checklist"
        case .custom: return "star"
        }
    }
}

public enum Effort: String, Codable, CaseIterable, Sendable {
    case quickWin, everyday, solid, heavy, major, epic

    public var title: String {
        switch self {
        case .quickWin: return "Quick win"
        case .everyday: return "Everyday effort"
        case .solid: return "Solid effort"
        case .heavy: return "Heavy lifting"
        case .major: return "Major accomplishment"
        case .epic: return "Epic achievement"
        }
    }

    public var suggestedRange: ClosedRange<Int> {
        switch self {
        case .quickWin: return 10...25
        case .everyday: return 25...50
        case .solid: return 50...100
        case .heavy: return 100...250
        case .major: return 250...500
        case .epic: return 500...2000
        }
    }
}

public enum ApprovalPolicy: String, Codable, CaseIterable, Sendable {
    case requiresApproval, autoApprove
}

public enum Recurrence: String, Codable, CaseIterable, Sendable {
    case once, daily, weekly

    public var title: String {
        switch self {
        case .once: return "One time"
        case .daily: return "Every day"
        case .weekly: return "Every week"
        }
    }
}

public struct TaskTemplate: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var householdID: UUID
    public var title: String
    public var details: String
    public var category: TaskCategory
    public var defaultPoints: Int
    public var checklist: [String]
    public var approvalPolicy: ApprovalPolicy
    public var isActive: Bool

    public init(id: UUID = UUID(), householdID: UUID, title: String, details: String = "", category: TaskCategory,
                defaultPoints: Int, checklist: [String] = [], approvalPolicy: ApprovalPolicy = .requiresApproval, isActive: Bool = true) {
        self.id = id
        self.householdID = householdID
        self.title = title
        self.details = details
        self.category = category
        self.defaultPoints = defaultPoints
        self.checklist = checklist
        self.approvalPolicy = approvalPolicy
        self.isActive = isActive
    }
}

public struct TaskAssignment: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var householdID: UUID
    public var templateID: UUID
    public var assigneeID: UUID
    public var recurrence: Recurrence
    /// First local due date (start of day in household time zone is used as the series anchor).
    public var startDate: Date
    public var endDate: Date?
    public var pointsOverride: Int?
    public var isActive: Bool

    public init(id: UUID, householdID: UUID, templateID: UUID, assigneeID: UUID, recurrence: Recurrence, startDate: Date, endDate: Date?, pointsOverride: Int?, isActive: Bool) {
        self.id = id
        self.householdID = householdID
        self.templateID = templateID
        self.assigneeID = assigneeID
        self.recurrence = recurrence
        self.startDate = startDate
        self.endDate = endDate
        self.pointsOverride = pointsOverride
        self.isActive = isActive
    }
}

public enum TaskStatus: String, Codable, CaseIterable, Sendable {
    case assigned, submitted, approved, returned, canceled, expired

    public var title: String {
        switch self {
        case .assigned: return "To do"
        case .submitted: return "Pending review"
        case .approved: return "Approved"
        case .returned: return "Returned"
        case .canceled: return "Canceled"
        case .expired: return "Expired"
        }
    }

    public var isOpen: Bool { self == .assigned || self == .returned }
}

public struct ChecklistItem: Codable, Hashable, Sendable, Identifiable {
    public var id: Int
    public var title: String
    public var done: Bool

    public init(id: Int, title: String, done: Bool) {
        self.id = id
        self.title = title
        self.done = done
    }
}

/// A single dated instance of an assignment. Title, points and rules are snapshotted at creation.
public struct TaskOccurrence: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var householdID: UUID
    public var assignmentID: UUID
    /// Unique per assignment and local schedule date, e.g. "<assignment>|2026-11-29".
    public var occurrenceKey: String
    public var title: String
    public var details: String
    public var category: TaskCategory
    public var points: Int
    public var approvalPolicy: ApprovalPolicy
    public var assigneeID: UUID
    public var dueAt: Date
    public var status: TaskStatus
    public var checklist: [ChecklistItem]
    public var note: String?
    public var returnReason: String?
    public var submittedAt: Date?
    public var reviewedAt: Date?
    public var reviewerID: UUID?
    public var version: Int
    public var history: [TaskHistoryEntry]

    public init(id: UUID, householdID: UUID, assignmentID: UUID, occurrenceKey: String, title: String, details: String, category: TaskCategory, points: Int, approvalPolicy: ApprovalPolicy, assigneeID: UUID, dueAt: Date, status: TaskStatus, checklist: [ChecklistItem], note: String?, returnReason: String?, submittedAt: Date?, reviewedAt: Date?, reviewerID: UUID?, version: Int, history: [TaskHistoryEntry]) {
        self.id = id
        self.householdID = householdID
        self.assignmentID = assignmentID
        self.occurrenceKey = occurrenceKey
        self.title = title
        self.details = details
        self.category = category
        self.points = points
        self.approvalPolicy = approvalPolicy
        self.assigneeID = assigneeID
        self.dueAt = dueAt
        self.status = status
        self.checklist = checklist
        self.note = note
        self.returnReason = returnReason
        self.submittedAt = submittedAt
        self.reviewedAt = reviewedAt
        self.reviewerID = reviewerID
        self.version = version
        self.history = history
    }
}

public struct TaskHistoryEntry: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var at: Date
    public var actorID: UUID
    public var status: TaskStatus
    public var message: String?

    public init(id: UUID, at: Date, actorID: UUID, status: TaskStatus, message: String?) {
        self.id = id
        self.at = at
        self.actorID = actorID
        self.status = status
        self.message = message
    }
}

public enum ReviewDecision: Codable, Hashable, Sendable {
    case approve
    case returnTask(reason: String)
}

// MARK: - Wallet (section 10)

public enum PointEventType: String, Codable, Sendable {
    case taskAward, bonus, adjustment, reserve, release, redeem, refund

    public var title: String {
        switch self {
        case .taskAward: return "Task approved"
        case .bonus: return "Bonus"
        case .adjustment: return "Adjustment"
        case .reserve: return "Points reserved"
        case .release: return "Reservation released"
        case .redeem: return "Reward redeemed"
        case .refund: return "Refund"
        }
    }

    /// Counts toward lifetime earned.
    public var isEarning: Bool { self == .taskAward || self == .bonus }
}

/// Append-only ledger entry. Clients never write these directly.
public struct PointEvent: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var householdID: UUID
    public var memberID: UUID
    public var type: PointEventType
    public var postedDelta: Int
    public var reservedDelta: Int
    /// Unique per type, e.g. the occurrence ID for an award. Backstops double-crediting.
    public var sourceID: String
    public var actorID: UUID
    public var createdAt: Date
    public var memo: String

    public init(id: UUID, householdID: UUID, memberID: UUID, type: PointEventType, postedDelta: Int, reservedDelta: Int, sourceID: String, actorID: UUID, createdAt: Date, memo: String) {
        self.id = id
        self.householdID = householdID
        self.memberID = memberID
        self.type = type
        self.postedDelta = postedDelta
        self.reservedDelta = reservedDelta
        self.sourceID = sourceID
        self.actorID = actorID
        self.createdAt = createdAt
        self.memo = memo
    }
}

public struct WalletSummary: Codable, Hashable, Sendable {
    public var posted: Int
    public var reserved: Int
    public var pending: Int
    public var lifetimeEarned: Int
    public var earnedThisWeek: Int

    public var available: Int { posted - reserved }

    public static let zero = WalletSummary(posted: 0, reserved: 0, pending: 0, lifetimeEarned: 0, earnedThisWeek: 0)
}

// MARK: - Rewards (section 11)

public enum RewardCategory: String, Codable, CaseIterable, Sendable, Identifiable {
    case screenTime, familyTime, experiences, hobbies, gaming, wellness, sports, travel, custom
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .screenTime: return "Screen time"
        case .familyTime: return "Family time"
        case .experiences: return "Experiences"
        case .hobbies: return "Hobbies"
        case .gaming: return "Gaming"
        case .wellness: return "Wellness"
        case .sports: return "Sports"
        case .travel: return "Travel"
        case .custom: return "Custom"
        }
    }

    public var symbol: String {
        switch self {
        case .screenTime: return "iphone"
        case .familyTime: return "fork.knife"
        case .experiences: return "ticket"
        case .hobbies: return "paintpalette"
        case .gaming: return "gamecontroller"
        case .wellness: return "leaf.circle"
        case .sports: return "figure.golf"
        case .travel: return "airplane"
        case .custom: return "gift"
        }
    }
}

public struct Reward: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var householdID: UUID
    public var name: String
    public var details: String
    public var category: RewardCategory
    public var cost: Int
    /// nil means every member who passes the age rule.
    public var eligibleMemberIDs: [UUID]?
    public var adultsOnly: Bool
    /// nil means unlimited.
    public var quantityRemaining: Int?
    public var fulfillmentNotes: String
    public var isActive: Bool
    public var version: Int
    /// Set when the reward belongs to an opt-in pack. Pack rewards are adults-only and hidden unless the pack is on.
    public var pack: ContentPack? = nil
    /// Partner-to-partner reward: the member who offers it. They can't redeem their own offer.
    public var offeredByMemberID: UUID? = nil

    public init(id: UUID = UUID(), householdID: UUID, name: String, details: String = "", category: RewardCategory, cost: Int,
                eligibleMemberIDs: [UUID]? = nil, adultsOnly: Bool = false, quantityRemaining: Int? = nil,
                fulfillmentNotes: String = "", isActive: Bool = true, version: Int = 1) {
        self.id = id
        self.householdID = householdID
        self.name = name
        self.details = details
        self.category = category
        self.cost = cost
        self.eligibleMemberIDs = eligibleMemberIDs
        self.adultsOnly = adultsOnly
        self.quantityRemaining = quantityRemaining
        self.fulfillmentNotes = fulfillmentNotes
        self.isActive = isActive
        self.version = version
    }

    public func isEligible(_ member: Member) -> Bool {
        guard isActive, member.householdID == householdID else { return false }
        if (adultsOnly || pack != nil) && member.isChild { return false }
        if offeredByMemberID == member.id { return false }
        if let ids = eligibleMemberIDs, !ids.contains(member.id) { return false }
        return true
    }
}

public enum RedemptionStatus: String, Codable, CaseIterable, Sendable {
    case requested, approved, fulfilled, declined, canceled, refunded

    public var title: String {
        switch self {
        case .requested: return "Requested"
        case .approved: return "Approved"
        case .fulfilled: return "Fulfilled"
        case .declined: return "Declined"
        case .canceled: return "Canceled"
        case .refunded: return "Refunded"
        }
    }

    public var isActive: Bool { self == .requested || self == .approved }
}

public struct Redemption: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var householdID: UUID
    public var rewardID: UUID
    public var memberID: UUID
    public var rewardName: String
    public var costSnapshot: Int
    public var status: RedemptionStatus
    public var requestedAt: Date
    public var decidedAt: Date?
    public var deciderID: UUID?
    public var decisionNote: String?
    public var fulfilledAt: Date?
    public var version: Int

    public init(id: UUID, householdID: UUID, rewardID: UUID, memberID: UUID, rewardName: String, costSnapshot: Int, status: RedemptionStatus, requestedAt: Date, decidedAt: Date?, deciderID: UUID?, decisionNote: String?, fulfilledAt: Date?, version: Int) {
        self.id = id
        self.householdID = householdID
        self.rewardID = rewardID
        self.memberID = memberID
        self.rewardName = rewardName
        self.costSnapshot = costSnapshot
        self.status = status
        self.requestedAt = requestedAt
        self.decidedAt = decidedAt
        self.deciderID = deciderID
        self.decisionNote = decisionNote
        self.fulfilledAt = fulfilledAt
        self.version = version
    }
}

// MARK: - Notifications and audit

public struct InboxItem: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var memberID: UUID
    public var message: String
    public var createdAt: Date
    public var readAt: Date?

    public init(id: UUID, memberID: UUID, message: String, createdAt: Date, readAt: Date?) {
        self.id = id
        self.memberID = memberID
        self.message = message
        self.createdAt = createdAt
        self.readAt = readAt
    }
}

public struct AuditEvent: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var householdID: UUID
    public var actorID: UUID
    public var action: String
    public var entityID: String
    public var at: Date

    public init(id: UUID, householdID: UUID, actorID: UUID, action: String, entityID: String, at: Date) {
        self.id = id
        self.householdID = householdID
        self.actorID = actorID
        self.action = action
        self.entityID = entityID
        self.at = at
    }
}
