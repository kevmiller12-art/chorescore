import Foundation

/// Voice library from blueprint section 02. Keep user-facing copy here so web and iOS stay aligned.
public enum BrandCopy {
    public static let tagline = "Do more. Earn more. Live more."
    public static let promise = "Everyday effort. Extraordinary rewards."
    public static let welcome = "Ready to score?"
    public static let taskSubmitted = "Nice work. Your points are pending."
    public static let approved = "Boom! Points in the bank."
    public static let returned = "Almost there. Check the feedback and try again."
    public static let rewardUnlocked = "You earned it. Go enjoy it."
    public static let sevenDayStreak = "Seven days strong. Keep it going."
    public static let overdue = "Still on the board. You've got this."
    public static let emptyTasks = "All caught up. Enjoy the win."
    public static let redemptionRequested = "Your reward request is in."
    public static let fulfilled = "Hard work pays off."
    public static let boardGreeting = "Make today count."
    public static let pendingExplainer = "Pending points are for tasks waiting on review. They become available once approved."
    public static let householdFunded = "Rewards are set and provided by your household. Points have no cash value."
}

/// Goal calculator from blueprint section 12.
public struct GoalEstimate: Equatable, Sendable {
    public var remaining: Int
    public var progress: Double
    /// nil when there is no reliable estimate (no earning history).
    public var estimatedWeeks: Int?

    public static func calculate(available: Int, target: Int, weeklyRate: Int) -> GoalEstimate {
        let remaining = max(0, target - available)
        let progress = target <= 0 ? 1 : min(1, Double(max(0, available)) / Double(target))
        let weeks: Int?
        if remaining == 0 {
            weeks = 0
        } else if weeklyRate > 0 {
            weeks = (remaining + weeklyRate - 1) / weeklyRate
        } else {
            weeks = nil
        }
        return GoalEstimate(remaining: remaining, progress: progress, estimatedWeeks: weeks)
    }
}
