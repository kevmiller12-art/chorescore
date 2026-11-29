import Foundation

/// Synthetic demonstration data. Clearly nonproduction (blueprint section 13): names are fictional and no real
/// child information is used.
public enum DemoSeed {
    public static func starterTemplates(householdID: UUID) -> [TaskTemplate] {
        [
            TaskTemplate(householdID: householdID, title: "Take out the trash", category: .household, defaultPoints: 25,
                         checklist: ["Kitchen bin", "Bathroom bins", "Bins to the curb"]),
            TaskTemplate(householdID: householdID, title: "Make your bed", category: .household, defaultPoints: 10),
            TaskTemplate(householdID: householdID, title: "Do the dishes", category: .cleaning, defaultPoints: 30,
                         checklist: ["Load or wash", "Wipe the counters"]),
            TaskTemplate(householdID: householdID, title: "Feed the pets", category: .pets, defaultPoints: 25),
            TaskTemplate(householdID: householdID, title: "Homework time", category: .academics, defaultPoints: 30),
            TaskTemplate(householdID: householdID, title: "Clean the bathroom", category: .cleaning, defaultPoints: 75,
                         checklist: ["Sink and mirror", "Toilet", "Floor"]),
            TaskTemplate(householdID: householdID, title: "Read a book chapter", category: .personal, defaultPoints: 50),
            TaskTemplate(householdID: householdID, title: "Workout", category: .fitness, defaultPoints: 50,
                         approvalPolicy: .requiresApproval),
            TaskTemplate(householdID: householdID, title: "Wash the car", category: .automotive, defaultPoints: 100,
                         checklist: ["Rinse", "Soap and scrub", "Dry", "Vacuum inside"]),
            TaskTemplate(householdID: householdID, title: "Mow the lawn", category: .outdoor, defaultPoints: 150),
            TaskTemplate(householdID: householdID, title: "Garage clean-out", category: .homeImprovement, defaultPoints: 300),
        ]
    }

    public static func starterRewards(householdID: UUID, mode: HouseholdMode) -> [Reward] {
        var rewards: [Reward] = []
        if mode == .family {
            rewards += [
                Reward(householdID: householdID, name: "Extra 30 minutes gaming", category: .gaming, cost: 100,
                       fulfillmentNotes: "Use it on any weekend day."),
                Reward(householdID: householdID, name: "Extra hour phone time", category: .screenTime, cost: 200),
                Reward(householdID: householdID, name: "Choose family dinner", category: .familyTime, cost: 300,
                       fulfillmentNotes: "Pick any night this week."),
                Reward(householdID: householdID, name: "Family entertainment outing", category: .experiences, cost: 5_000),
            ]
        }
        rewards += [
            Reward(householdID: householdID, name: "Afternoon hobby time", category: .hobbies, cost: 500),
            Reward(householdID: householdID, name: "New video game", category: .gaming, cost: 3_500, quantityRemaining: 2),
        ]
        // Adults-only rewards are never shown to child profiles.
        do {
            rewards += [
                Reward(householdID: householdID, name: "Spa or nail appointment", category: .wellness, cost: 1_500, adultsOnly: true),
                Reward(householdID: householdID, name: "Golf or night out with friends",
                       details: "A few hours out, on a day you agree on together.", category: .sports, cost: 3_000, adultsOnly: true),
                Reward(householdID: householdID, name: "Weekend getaway", category: .travel, cost: 10_000, adultsOnly: true),
            ]
        }
        return rewards
    }

    public static func makeStore(now: Date) -> DemoStore {
        var store = DemoStore()
        let timeZone = TimeZone.current.identifier
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZone) ?? .current
        let today = calendar.startOfDay(for: now)
        func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today) ?? today }

        // Family board
        let family = Household(name: "Demo Family", mode: .family, timeZoneID: timeZone)
        let alex = Member(householdID: family.id, displayName: "Alex", role: .owner, avatarSymbol: "star.circle.fill")
        let jordan = Member(householdID: family.id, displayName: "Jordan", role: .coAdmin, avatarSymbol: "bolt.circle.fill")
        let riley = Member(householdID: family.id, displayName: "Riley", role: .child, ageBand: .teen,
                           guardianIDs: [alex.id, jordan.id], consentRecordedAt: day(-30), avatarSymbol: "music.note")
        let sam = Member(householdID: family.id, displayName: "Sam", role: .child, ageBand: .age8to12,
                         guardianIDs: [alex.id, jordan.id], consentRecordedAt: day(-30), avatarSymbol: "face.smiling")
        store.households.append(family)
        store.members += [alex, jordan, riley, sam]

        let templates = starterTemplates(householdID: family.id)
        store.templates += templates
        store.rewards += starterRewards(householdID: family.id, mode: .family)
        func template(_ title: String) -> TaskTemplate { templates.first { $0.title == title }! }

        func assign(_ title: String, to member: Member, _ recurrence: Recurrence, start: Date, points: Int? = nil) -> TaskAssignment {
            let assignment = TaskAssignment(id: UUID(), householdID: family.id, templateID: template(title).id, assigneeID: member.id,
                                            recurrence: recurrence, startDate: start, endDate: nil, pointsOverride: points, isActive: true)
            store.assignments.append(assignment)
            return assignment
        }
        _ = assign("Take out the trash", to: sam, .daily, start: day(0))
        _ = assign("Homework time", to: sam, .daily, start: day(0))
        _ = assign("Feed the pets", to: riley, .daily, start: day(0))
        _ = assign("Wash the car", to: riley, .once, start: day(0))
        _ = assign("Clean the bathroom", to: jordan, .weekly, start: day(0))
        _ = assign("Mow the lawn", to: alex, .once, start: day(1))
        _ = assign("Do the dishes", to: alex, .daily, start: day(0))
        let yesterdayDishes = assign("Do the dishes", to: riley, .once, start: day(-1))

        // A submission waiting for review, so the approval queue has something in it.
        let dishes = template("Do the dishes")
        let pendingKey = "\(yesterdayDishes.id.uuidString)|\(InMemoryChoreScoreService.localDateKey(day(-1), calendar: calendar))"
        let pending = TaskOccurrence(
            id: UUID(), householdID: family.id, assignmentID: yesterdayDishes.id, occurrenceKey: pendingKey, title: dishes.title,
            details: dishes.details, category: dishes.category, points: dishes.defaultPoints, approvalPolicy: .requiresApproval,
            assigneeID: riley.id, dueAt: today.addingTimeInterval(-60), status: .submitted,
            checklist: dishes.checklist.enumerated().map { ChecklistItem(id: $0.offset, title: $0.element, done: true) },
            note: "Did the pans too.", returnReason: nil, submittedAt: now.addingTimeInterval(-3_600), reviewedAt: nil,
            reviewerID: nil, version: 2,
            history: [TaskHistoryEntry(id: UUID(), at: now.addingTimeInterval(-3_600), actorID: riley.id, status: .submitted, message: "Did the pans too.")])
        store.occurrences[pending.id] = pending
        store.occurrenceKeys[pendingKey] = pending.id

        // Earning history so balances look lived-in. Marked as demo in the memo.
        func earn(_ member: Member, _ points: Int, _ memo: String, daysAgo: Int) {
            store.events.append(PointEvent(id: UUID(), householdID: member.householdID, memberID: member.id, type: .taskAward,
                                           postedDelta: points, reservedDelta: 0, sourceID: "seed:\(UUID())", actorID: alex.id,
                                           createdAt: now.addingTimeInterval(Double(-daysAgo) * 86_400 - 3_600), memo: memo))
        }
        earn(alex, 1_500, "Garage clean-out (demo history)", daysAgo: 20)
        earn(alex, 600, "Landscaping weekend (demo history)", daysAgo: 12)
        earn(alex, 150, "Mow the lawn", daysAgo: 5)
        earn(alex, 200, "Home office shelves", daysAgo: 2)
        earn(jordan, 900, "Kitchen deep clean (demo history)", daysAgo: 14)
        earn(jordan, 75, "Clean the bathroom", daysAgo: 7)
        earn(riley, 400, "Weekly chores (demo history)", daysAgo: 9)
        earn(riley, 100, "Wash the car", daysAgo: 3)
        earn(riley, 25, "Feed the pets", daysAgo: 1)
        earn(sam, 180, "Weekly chores (demo history)", daysAgo: 8)
        earn(sam, 25, "Take out the trash", daysAgo: 1)

        // Individual board, used to demonstrate a second, isolated household.
        let solo = Household(name: "Morgan's Goals", mode: .individual, timeZoneID: timeZone)
        let morgan = Member(householdID: solo.id, displayName: "Morgan", role: .owner, avatarSymbol: "figure.run.circle.fill")
        store.households.append(solo)
        store.members.append(morgan)
        let soloTemplates = [
            TaskTemplate(householdID: solo.id, title: "Morning run", category: .fitness, defaultPoints: 50, approvalPolicy: .autoApprove),
            TaskTemplate(householdID: solo.id, title: "Read 20 pages", category: .personal, defaultPoints: 30, approvalPolicy: .autoApprove),
            TaskTemplate(householdID: solo.id, title: "Meal prep", category: .household, defaultPoints: 75),
        ]
        store.templates += soloTemplates
        store.rewards += starterRewards(householdID: solo.id, mode: .individual)
        for t in soloTemplates.prefix(2) {
            store.assignments.append(TaskAssignment(id: UUID(), householdID: solo.id, templateID: t.id, assigneeID: morgan.id,
                                                    recurrence: .daily, startDate: day(0), endDate: nil, pointsOverride: nil, isActive: true))
        }
        earn(morgan, 1_200, "Personal goals (demo history)", daysAgo: 10)

        store.inbox.append(InboxItem(id: UUID(), memberID: alex.id, message: "A task is ready for review.", createdAt: now.addingTimeInterval(-3_600), readAt: nil))
        store.inbox.append(InboxItem(id: UUID(), memberID: jordan.id, message: "A task is ready for review.", createdAt: now.addingTimeInterval(-3_600), readAt: nil))
        return store
    }
}
