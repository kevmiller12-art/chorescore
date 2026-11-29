import Foundation
import ChoreScoreKit

// Wire formats for the tables in supabase/migrations. Kept separate from the domain models so the database
// can use snake_case and plain strings while the app keeps its enums.

struct HouseholdRow: Decodable {
    let id: UUID
    let name: String
    let mode: String
    let timeZone: String
    let adultsCanApprove: Bool
    let selfApprovalAllowed: Bool
    let enabledPacks: [String]

    enum CodingKeys: String, CodingKey {
        case id, name, mode
        case timeZone = "time_zone"
        case adultsCanApprove = "adults_can_approve"
        case selfApprovalAllowed = "self_approval_allowed"
        case enabledPacks = "enabled_packs"
    }

    var model: Household {
        var household = Household(id: id, name: name, mode: HouseholdMode(rawValue: mode) ?? .family, timeZoneID: timeZone,
                                  adultsCanApprove: adultsCanApprove, selfApprovalAllowed: selfApprovalAllowed)
        household.enabledPacks = enabledPacks.compactMap(ContentPack.init(rawValue:))
        return household
    }
}

struct MembershipRow: Decodable {
    let id: UUID
    let householdId: UUID
    let profileId: UUID?
    let displayName: String
    let role: String
    let ageBand: String?
    let avatarSymbol: String
    let consentRecordedAt: Date?
    let isActive: Bool

    enum CodingKeys: String, CodingKey {
        case id, role
        case householdId = "household_id"
        case profileId = "profile_id"
        case displayName = "display_name"
        case ageBand = "age_band"
        case avatarSymbol = "avatar_symbol"
        case consentRecordedAt = "consent_recorded_at"
        case isActive = "is_active"
    }

    var model: Member {
        Member(id: id, householdID: householdId, displayName: displayName, role: MemberRole(rawValue: role) ?? .adult,
               ageBand: ageBand.flatMap(AgeBand.init(wireValue:)), guardianIDs: [], consentRecordedAt: consentRecordedAt,
               avatarSymbol: avatarSymbol, isActive: isActive)
    }
}

extension AgeBand {
    init?(wireValue: String) {
        switch wireValue {
        case "under8": self = .under8
        case "age8to12": self = .age8to12
        case "teen": self = .teen
        default: return nil
        }
    }

    var wireValue: String {
        switch self {
        case .under8: return "under8"
        case .age8to12: return "age8to12"
        case .teen: return "teen"
        }
    }
}

struct InvitationRow: Decodable {
    let id: UUID
    let householdId: UUID
    let email: String
    let role: String
    let createdAt: Date
    let expiresAt: Date
    let acceptedAt: Date?
    let revokedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, email, role
        case householdId = "household_id"
        case createdAt = "created_at"
        case expiresAt = "expires_at"
        case acceptedAt = "accepted_at"
        case revokedAt = "revoked_at"
    }

    var model: Invitation {
        Invitation(id: id, householdID: householdId, email: email, role: MemberRole(rawValue: role) ?? .adult,
                   createdAt: createdAt, expiresAt: expiresAt, revoked: revokedAt != nil)
    }
}

struct TemplateRow: Decodable {
    let id: UUID
    let householdId: UUID
    let title: String
    let details: String
    let category: String
    let defaultPoints: Int
    let checklist: [String]
    let approvalPolicy: String
    let isActive: Bool

    enum CodingKeys: String, CodingKey {
        case id, title, details, category, checklist
        case householdId = "household_id"
        case defaultPoints = "default_points"
        case approvalPolicy = "approval_policy"
        case isActive = "is_active"
    }

    var model: TaskTemplate {
        TaskTemplate(id: id, householdID: householdId, title: title, details: details,
                     category: TaskCategory(rawValue: category) ?? .custom, defaultPoints: defaultPoints, checklist: checklist,
                     approvalPolicy: ApprovalPolicy(rawValue: approvalPolicy) ?? .requiresApproval, isActive: isActive)
    }
}

struct OccurrenceRow: Decodable {
    let id: UUID
    let householdId: UUID
    let assignmentId: UUID
    let localDate: String
    let title: String
    let details: String
    let category: String
    let points: Int
    let approvalPolicy: String
    let assigneeId: UUID
    let dueAt: Date
    let status: String
    let checklist: [ChecklistItem]
    let note: String?
    let returnReason: String?
    let submittedAt: Date?
    let reviewedAt: Date?
    let reviewerId: UUID?
    let version: Int

    enum CodingKeys: String, CodingKey {
        case id, title, details, category, points, status, checklist, note, version
        case householdId = "household_id"
        case assignmentId = "assignment_id"
        case localDate = "local_date"
        case approvalPolicy = "approval_policy"
        case assigneeId = "assignee_id"
        case dueAt = "due_at"
        case returnReason = "return_reason"
        case submittedAt = "submitted_at"
        case reviewedAt = "reviewed_at"
        case reviewerId = "reviewer_id"
    }

    func model(history: [TaskHistoryEntry]) -> TaskOccurrence {
        TaskOccurrence(id: id, householdID: householdId, assignmentID: assignmentId, occurrenceKey: "\(assignmentId)|\(localDate)",
                       title: title, details: details, category: TaskCategory(rawValue: category) ?? .custom, points: points,
                       approvalPolicy: ApprovalPolicy(rawValue: approvalPolicy) ?? .requiresApproval, assigneeID: assigneeId,
                       dueAt: dueAt, status: TaskStatus(rawValue: status) ?? .assigned, checklist: checklist, note: note,
                       returnReason: returnReason, submittedAt: submittedAt, reviewedAt: reviewedAt, reviewerID: reviewerId,
                       version: version, history: history)
    }
}

struct TaskEventRow: Decodable {
    let id: UUID
    let occurrenceId: UUID
    let actorId: UUID
    let status: String
    let message: String?
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id, status, message
        case occurrenceId = "occurrence_id"
        case actorId = "actor_id"
        case createdAt = "created_at"
    }

    var model: TaskHistoryEntry {
        TaskHistoryEntry(id: id, at: createdAt, actorID: actorId, status: TaskStatus(rawValue: status) ?? .assigned, message: message)
    }
}

struct PointEventRow: Decodable {
    let id: UUID
    let householdId: UUID
    let memberId: UUID
    let eventType: String
    let postedDelta: Int
    let reservedDelta: Int
    let sourceId: String
    let actorId: UUID
    let memo: String
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id, memo
        case householdId = "household_id"
        case memberId = "member_id"
        case eventType = "event_type"
        case postedDelta = "posted_delta"
        case reservedDelta = "reserved_delta"
        case sourceId = "source_id"
        case actorId = "actor_id"
        case createdAt = "created_at"
    }

    var model: PointEvent {
        PointEvent(id: id, householdID: householdId, memberID: memberId, type: PointEventType(rawValue: eventType) ?? .adjustment,
                   postedDelta: postedDelta, reservedDelta: reservedDelta, sourceID: sourceId, actorID: actorId,
                   createdAt: createdAt, memo: memo)
    }
}

struct RewardRow: Decodable {
    let id: UUID
    let householdId: UUID
    let name: String
    let details: String
    let category: String
    let cost: Int
    let eligibleMemberIds: [UUID]?
    let adultsOnly: Bool
    let quantityRemaining: Int?
    let fulfillmentNotes: String
    let pack: String?
    let offeredByMemberId: UUID?
    let isActive: Bool
    let version: Int

    enum CodingKeys: String, CodingKey {
        case id, name, details, category, cost, pack, version
        case householdId = "household_id"
        case eligibleMemberIds = "eligible_member_ids"
        case adultsOnly = "adults_only"
        case quantityRemaining = "quantity_remaining"
        case fulfillmentNotes = "fulfillment_notes"
        case offeredByMemberId = "offered_by_member_id"
        case isActive = "is_active"
    }

    var model: Reward {
        var reward = Reward(id: id, householdID: householdId, name: name, details: details,
                            category: RewardCategory(rawValue: category) ?? .custom, cost: cost, eligibleMemberIDs: eligibleMemberIds,
                            adultsOnly: adultsOnly, quantityRemaining: quantityRemaining, fulfillmentNotes: fulfillmentNotes,
                            isActive: isActive, version: version)
        reward.pack = pack.flatMap(ContentPack.init(rawValue:))
        reward.offeredByMemberID = offeredByMemberId
        return reward
    }
}

struct RedemptionRow: Decodable {
    let id: UUID
    let householdId: UUID
    let rewardId: UUID
    let memberId: UUID
    let rewardName: String
    let costSnapshot: Int
    let status: String
    let requestedAt: Date
    let decidedAt: Date?
    let deciderId: UUID?
    let decisionNote: String?
    let fulfilledAt: Date?
    let version: Int

    enum CodingKeys: String, CodingKey {
        case id, status, version
        case householdId = "household_id"
        case rewardId = "reward_id"
        case memberId = "member_id"
        case rewardName = "reward_name"
        case costSnapshot = "cost_snapshot"
        case requestedAt = "requested_at"
        case decidedAt = "decided_at"
        case deciderId = "decider_id"
        case decisionNote = "decision_note"
        case fulfilledAt = "fulfilled_at"
    }

    var model: Redemption {
        Redemption(id: id, householdID: householdId, rewardID: rewardId, memberID: memberId, rewardName: rewardName,
                   costSnapshot: costSnapshot, status: RedemptionStatus(rawValue: status) ?? .requested, requestedAt: requestedAt,
                   decidedAt: decidedAt, deciderID: deciderId, decisionNote: decisionNote, fulfilledAt: fulfilledAt, version: version)
    }
}

struct NotificationRow: Decodable {
    let id: UUID
    let memberId: UUID
    let message: String
    let createdAt: Date
    let readAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, message
        case memberId = "member_id"
        case createdAt = "created_at"
        case readAt = "read_at"
    }

    var model: InboxItem { InboxItem(id: id, memberID: memberId, message: message, createdAt: createdAt, readAt: readAt) }
}

struct AuditRow: Decodable {
    let id: UUID
    let householdId: UUID
    let actorId: UUID
    let action: String
    let entityId: String
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id, action
        case householdId = "household_id"
        case actorId = "actor_id"
        case entityId = "entity_id"
        case createdAt = "created_at"
    }

    var model: AuditEvent { AuditEvent(id: id, householdID: householdId, actorID: actorId, action: action, entityID: entityId, at: createdAt) }
}

/// Parameters for a database function call. Keys match the function's argument names exactly.
struct RPCParams: Encodable, Sendable {
    enum Value: Encodable, Sendable {
        case string(String?)
        case int(Int?)
        case bool(Bool?)
        case uuid(UUID?)
        case strings([String]?)
        case bools([Bool]?)
        case uuids([UUID]?)

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .string(let v): if let v { try container.encode(v) } else { try container.encodeNil() }
            case .int(let v): if let v { try container.encode(v) } else { try container.encodeNil() }
            case .bool(let v): if let v { try container.encode(v) } else { try container.encodeNil() }
            case .uuid(let v): if let v { try container.encode(v.uuidString.lowercased()) } else { try container.encodeNil() }
            case .strings(let v): if let v { try container.encode(v) } else { try container.encodeNil() }
            case .bools(let v): if let v { try container.encode(v) } else { try container.encodeNil() }
            case .uuids(let v): if let v { try container.encode(v.map { $0.uuidString.lowercased() }) } else { try container.encodeNil() }
            }
        }
    }

    struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ string: String) { stringValue = string }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    let values: [String: Value]

    init(_ values: [String: Value]) { self.values = values }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        for (key, value) in values { try container.encode(value, forKey: Key(key)) }
    }
}
