import Foundation

/// Default permissions matrix from blueprint section 07.
/// The demo service enforces these on every call; the Supabase backend must enforce the same rules server-side.
/// The UI uses them only to hide controls, never as the source of truth.
public enum Permissions {
    public static func canManageHousehold(_ actor: Member) -> Bool {
        actor.role == .owner
    }

    public static func canInvite(_ actor: Member) -> Bool {
        actor.role.isAdmin
    }

    public static func canManageChildProfiles(_ actor: Member, household: Household) -> Bool {
        actor.role.isAdmin && household.mode == .family
    }

    public static func canManageTasks(_ actor: Member) -> Bool {
        actor.role.isAdmin
    }

    public static func canSubmit(_ actor: Member, occurrence: TaskOccurrence) -> Bool {
        actor.isActive && actor.householdID == occurrence.householdID && actor.id == occurrence.assigneeID
    }

    /// Whether `actor` may approve or return a submission by `assigneeID`.
    public static func canReview(_ actor: Member, assigneeID: UUID, household: Household) -> Bool {
        guard actor.isActive, actor.householdID == household.id, !actor.isChild else { return false }
        if actor.id == assigneeID {
            return household.selfApprovalAllowed
        }
        if actor.role.isAdmin { return true }
        return actor.role == .adult && household.adultsCanApprove
    }

    public static func canViewWallet(_ actor: Member, of member: Member) -> Bool {
        guard actor.householdID == member.householdID else { return false }
        return actor.id == member.id || actor.role.isAdmin
    }

    public static func canAdjustPoints(_ actor: Member) -> Bool {
        actor.role.isAdmin
    }

    public static func canManageRewards(_ actor: Member) -> Bool {
        actor.role.isAdmin
    }

    public static func canRequest(_ actor: Member, reward: Reward) -> Bool {
        actor.isActive && reward.isEligible(actor)
    }

    public static func canReviewRedemption(_ actor: Member, redemption: Redemption, household: Household) -> Bool {
        canReview(actor, assigneeID: redemption.memberID, household: household)
    }
}
