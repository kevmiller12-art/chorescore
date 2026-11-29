import SwiftUI
import ChoreScoreKit

struct Wordmark: View {
    var onDark = true
    var size: CGFloat = 28

    var body: some View {
        (Text("chore").foregroundStyle(onDark ? Color.white : CS.foreground)
            + Text("score").foregroundStyle(onDark ? CS.Palette.lime : CS.reward)
            + Text(".").foregroundStyle(onDark ? CS.Palette.lime : CS.reward))
            .font(.system(size: size, weight: .heavy, design: .rounded))
            .accessibilityLabel("Chore Score")
    }
}

struct PointsChip: View {
    let points: Int
    var prefix = "+"
    var tint: Color = CS.Palette.lime

    var body: some View {
        Text("\(prefix)\(points.formatted())")
            .font(CS.Typeface.chip)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .foregroundStyle(CS.Palette.navy)
            .background(tint, in: Capsule())
            .accessibilityLabel("\(points) points")
    }
}

struct StatusBadge: View {
    let status: TaskStatus
    var isOverdue = false

    var body: some View {
        Label(title, systemImage: symbol)
            .font(.caption.weight(.semibold))
            .labelStyle(.titleAndIcon)
            .foregroundStyle(color)
    }

    private var title: String { isOverdue && status.isOpen ? "Overdue" : status.title }

    private var symbol: String {
        if isOverdue && status.isOpen { return "clock.badge.exclamationmark" }
        switch status {
        case .assigned: return "circle"
        case .submitted: return "hourglass"
        case .approved: return "checkmark.seal.fill"
        case .returned: return "arrow.uturn.backward.circle"
        case .canceled, .expired: return "xmark.circle"
        }
    }

    private var color: Color {
        if isOverdue && status.isOpen { return CS.error }
        switch status {
        case .assigned: return CS.muted
        case .submitted: return CS.reward
        case .approved: return CS.success
        case .returned: return CS.error
        case .canceled, .expired: return CS.muted
        }
    }
}

struct RedemptionBadge: View {
    let status: RedemptionStatus

    var body: some View {
        Text(status.title)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(status == .requested || status == .fulfilled ? CS.Palette.navy : .white)
            .background(color, in: Capsule())
    }

    private var color: Color {
        switch status {
        case .requested: return CS.Palette.gold
        case .approved: return CS.Palette.violet
        case .fulfilled: return CS.Palette.lime
        case .declined, .canceled: return CS.Palette.slate
        case .refunded: return CS.Palette.green
        }
    }
}

struct MemberAvatar: View {
    let member: Member
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: member.avatarSymbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .frame(width: size, height: size)
            .foregroundStyle(CS.Palette.navy)
            .background(member.isChild ? CS.Palette.gold : CS.Palette.lime, in: Circle())
            .accessibilityLabel(member.displayName)
    }
}

struct ProgressRing: View {
    let progress: Double
    var lineWidth: CGFloat = 10
    var tint: Color = CS.Palette.lime

    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.2), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, progress)))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .accessibilityElement()
        .accessibilityLabel("\(Int(progress * 100)) percent")
    }
}

struct EmptyStateView: View {
    let symbol: String
    let title: String
    var message: String? = nil

    var body: some View {
        VStack(spacing: CS.Space.s) {
            Image(systemName: symbol)
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(CS.success)
            Text(title).font(.headline).foregroundStyle(CS.foreground)
            if let message {
                Text(message).font(.subheadline).foregroundStyle(CS.muted).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, CS.Space.xxl)
    }
}

struct SectionHeader: View {
    let title: String
    var trailing: String? = nil

    var body: some View {
        HStack {
            Text(title.uppercased())
                .font(.caption.weight(.bold))
                .tracking(1.2)
                .foregroundStyle(CS.muted)
            Spacer()
            if let trailing {
                Text(trailing).font(.caption.weight(.semibold)).foregroundStyle(CS.muted)
            }
        }
    }
}

/// Marks demonstration data as nonproduction (blueprint section 13).
struct DemoBanner: View {
    var body: some View {
        Label("Demo data. Nothing here is real or synced yet.", systemImage: "testtube.2")
            .font(.caption.weight(.semibold))
            .foregroundStyle(CS.Palette.navy)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(CS.Palette.gold.opacity(0.9), in: Capsule())
            .accessibilityLabel("Demo data, not real")
    }
}

struct ToastView: View {
    let toast: AppModel.Toast

    var body: some View {
        Label(toast.message, systemImage: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(toast.isError ? Color.white : CS.Palette.navy)
            .padding(.horizontal, CS.Space.l)
            .padding(.vertical, CS.Space.m)
            .background(toast.isError ? CS.Palette.red : CS.Palette.lime, in: Capsule())
            .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
            .padding(.horizontal)
            .accessibilityAddTraits(.isStaticText)
    }
}

struct TaskRow: View {
    let task: TaskOccurrence
    var assignee: Member?

    var body: some View {
        HStack(spacing: CS.Space.m) {
            Image(systemName: task.category.symbol)
                .font(.system(size: 18, weight: .semibold))
                .frame(width: 40, height: 40)
                .foregroundStyle(CS.foreground)
                .background(CS.background, in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text(task.title).font(.body.weight(.semibold)).foregroundStyle(CS.foreground)
                HStack(spacing: 6) {
                    if let assignee { Text(assignee.displayName).foregroundStyle(CS.muted) }
                    StatusBadge(status: task.status, isOverdue: task.isOverdue)
                }
                .font(.caption)
            }
            Spacer()
            PointsChip(points: task.points, tint: task.status == .approved ? CS.Palette.lime : CS.Palette.lime.opacity(0.85))
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

extension TaskOccurrence {
    var isOverdue: Bool { status.isOpen && dueAt < Date() }
}

struct RewardCard: View {
    let reward: Reward
    let available: Int

    var body: some View {
        VStack(alignment: .leading, spacing: CS.Space.s) {
            HStack {
                Image(systemName: reward.category.symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(CS.Palette.violet, in: RoundedRectangle(cornerRadius: 12))
                Spacer()
                if reward.adultsOnly {
                    Text("Adults").font(.caption2.weight(.bold)).foregroundStyle(CS.muted)
                }
            }
            Text(reward.name).font(.headline).foregroundStyle(CS.foreground).lineLimit(2, reservesSpace: true)
            Text(reward.cost.pts).font(CS.Typeface.chip).foregroundStyle(CS.reward)
            let estimate = GoalEstimate.calculate(available: available, target: reward.cost, weeklyRate: 0)
            ProgressView(value: estimate.progress)
                .tint(estimate.remaining == 0 ? CS.success : CS.reward)
            Text(estimate.remaining == 0 ? "Ready to redeem" : "\(estimate.remaining.formatted()) to go")
                .font(.caption).foregroundStyle(CS.muted)
        }
        .csCard()
        .accessibilityElement(children: .combine)
    }
}
