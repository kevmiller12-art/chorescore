import XCTest
@testable import ChoreScoreKit

/// Acceptance criteria from blueprint sections 09, 10, 11 and 27, run against the demo service.
final class CoreLoopTests: XCTestCase {
    var service: InMemoryChoreScoreService!
    var profiles: [DemoProfile] = []

    override func setUp() async throws {
        service = InMemoryChoreScoreService.demo()
        profiles = await service.demoProfiles()
    }

    private func member(_ name: String) -> Member {
        profiles.first { $0.member.displayName == name }!.member
    }

    @discardableResult
    private func signIn(_ name: String) async throws -> Member {
        try await service.signIn(memberID: member(name).id)
    }

    /// Admin creates a 100-point task for `assignee` due today and returns the occurrence.
    private func makeHundredPointTask(for assignee: String, policy: ApprovalPolicy = .requiresApproval) async throws -> TaskOccurrence {
        try await signIn("Alex")
        let template = try await service.saveTemplate(TaskTemplate(householdID: UUID(), title: "Test task \(UUID().uuidString.prefix(4))",
                                                                   category: .household, defaultPoints: 100, approvalPolicy: policy))
        let assignment = try await service.assignTask(templateID: template.id, assigneeID: member(assignee).id, recurrence: .once,
                                                      startDate: Date(), pointsOverride: nil)
        let all = try await service.occurrences(from: Date(), to: Date())
        return all.first { $0.assignmentID == assignment.id }!
    }

    // MARK: Section 09

    func testSubmitMovesPointsToPendingAndApproveMovesExactlyOnceToAvailable() async throws {
        let task = try await makeHundredPointTask(for: "Sam")
        try await signIn("Sam")
        let before = try await service.walletSummary(memberID: member("Sam").id)

        let submitted = try await service.submitTask(occurrenceID: task.id, expectedVersion: task.version, checklist: task.checklist,
                                                     note: "Done", idempotencyKey: "s1")
        let afterSubmit = try await service.walletSummary(memberID: member("Sam").id)
        XCTAssertEqual(afterSubmit.pending, before.pending + 100)
        XCTAssertEqual(afterSubmit.available, before.available)

        try await signIn("Alex")
        _ = try await service.reviewTask(occurrenceID: task.id, decision: .approve, expectedVersion: submitted.version, idempotencyKey: "r1")
        // Retry after a timeout with the same key: same answer, no second credit.
        _ = try await service.reviewTask(occurrenceID: task.id, decision: .approve, expectedVersion: submitted.version, idempotencyKey: "r1")
        let afterApprove = try await service.walletSummary(memberID: member("Sam").id)
        XCTAssertEqual(afterApprove.available, before.available + 100)
        XCTAssertEqual(afterApprove.lifetimeEarned, before.lifetimeEarned + 100)
        XCTAssertEqual(afterApprove.pending, before.pending)

        // A second device with a fresh key is told it's already done.
        do {
            _ = try await service.reviewTask(occurrenceID: task.id, decision: .approve, expectedVersion: submitted.version, idempotencyKey: "r2")
            XCTFail("Expected conflict")
        } catch let error as ChoreScoreError {
            XCTAssertEqual(error.code, "CONFLICT")
        }
        let ledger = try await service.ledger(memberID: member("Sam").id)
        XCTAssertEqual(ledger.filter { $0.sourceID == "award:\(task.id)" }.count, 1)
    }

    func testReturnedTaskClearsPendingAndCanBeResubmitted() async throws {
        let task = try await makeHundredPointTask(for: "Sam")
        try await signIn("Sam")
        let submitted = try await service.submitTask(occurrenceID: task.id, expectedVersion: 1, checklist: task.checklist, note: nil, idempotencyKey: "a")
        try await signIn("Alex")
        let returned = try await service.reviewTask(occurrenceID: task.id, decision: .returnTask(reason: "Missed the recycling"),
                                                    expectedVersion: submitted.version, idempotencyKey: "b")
        XCTAssertEqual(returned.status, .returned)
        try await signIn("Sam")
        let wallet = try await service.walletSummary(memberID: member("Sam").id)
        XCTAssertEqual(wallet.pending, 0)
        let resubmitted = try await service.submitTask(occurrenceID: task.id, expectedVersion: returned.version, checklist: returned.checklist,
                                                       note: "Got it", idempotencyKey: "c")
        XCTAssertEqual(resubmitted.status, .submitted)
        XCTAssertEqual(resubmitted.history.map(\.status), [.submitted, .returned, .submitted])
    }

    func testChildCannotApproveOwnTaskOrAdministerBoard() async throws {
        let task = try await makeHundredPointTask(for: "Sam")
        try await signIn("Sam")
        let submitted = try await service.submitTask(occurrenceID: task.id, expectedVersion: 1, checklist: task.checklist, note: nil, idempotencyKey: "a")
        await assertCode("FORBIDDEN") {
            _ = try await self.service.reviewTask(occurrenceID: task.id, decision: .approve, expectedVersion: submitted.version, idempotencyKey: "b")
        }
        await assertCode("FORBIDDEN") {
            _ = try await self.service.saveTemplate(TaskTemplate(householdID: UUID(), title: "Free points", category: .custom, defaultPoints: 5_000))
        }
        await assertCode("FORBIDDEN") {
            _ = try await self.service.adjustPoints(memberID: self.member("Sam").id, delta: 1_000, reason: "please", idempotencyKey: "c")
        }
        await assertCode("FORBIDDEN") {
            _ = try await self.service.inviteAdult(email: "friend@example.com", role: .coAdmin)
        }
    }

    func testOtherHouseholdCannotSeeOrActOnOccurrence() async throws {
        let task = try await makeHundredPointTask(for: "Sam")
        try await signIn("Morgan")
        await assertCode("NOT_FOUND") { _ = try await self.service.occurrence(id: task.id) }
        await assertCode("NOT_FOUND") {
            _ = try await self.service.reviewTask(occurrenceID: task.id, decision: .approve, expectedVersion: 1, idempotencyKey: "x")
        }
        await assertCode("NOT_FOUND") { _ = try await self.service.walletSummary(memberID: self.member("Sam").id) }
    }

    func testCanceledOrApprovedTaskCannotBeSubmittedAgain() async throws {
        let task = try await makeHundredPointTask(for: "Sam")
        let canceled = try await service.cancelTask(occurrenceID: task.id, expectedVersion: 1)
        try await signIn("Sam")
        await assertCode("CONFLICT") {
            _ = try await self.service.submitTask(occurrenceID: task.id, expectedVersion: canceled.version, checklist: [], note: nil, idempotencyKey: "z")
        }
    }

    func testStaleVersionIsRejected() async throws {
        let task = try await makeHundredPointTask(for: "Sam")
        try await signIn("Sam")
        _ = try await service.submitTask(occurrenceID: task.id, expectedVersion: 1, checklist: task.checklist, note: nil, idempotencyKey: "a")
        try await signIn("Alex")
        await assertCode("CONFLICT") {
            _ = try await self.service.reviewTask(occurrenceID: task.id, decision: .approve, expectedVersion: 1, idempotencyKey: "b")
        }
    }

    func testIndividualBoardAutoApprovesOwnTask() async throws {
        let morgan = try await signIn("Morgan")
        let before = try await service.walletSummary(memberID: morgan.id)
        let today = try await service.occurrences(from: Date(), to: Date())
        let run = try XCTUnwrap(today.first { $0.title == "Morning run" })
        let result = try await service.submitTask(occurrenceID: run.id, expectedVersion: run.version, checklist: run.checklist, note: nil, idempotencyKey: "m")
        XCTAssertEqual(result.status, .approved)
        let after = try await service.walletSummary(memberID: morgan.id)
        XCTAssertEqual(after.available, before.available + 50)
    }

    func testRecurringOccurrencesAreNotDuplicated() async throws {
        try await signIn("Alex")
        let end = Calendar.current.date(byAdding: .day, value: 6, to: Date())!
        let first = try await service.occurrences(from: Date(), to: end)
        let second = try await service.occurrences(from: Date(), to: end)
        XCTAssertEqual(first.count, second.count)
        XCTAssertEqual(Set(first.map(\.occurrenceKey)).count, first.count)
        let trash = first.filter { $0.title == "Take out the trash" }
        XCTAssertEqual(trash.count, 7)
    }

    // MARK: Sections 10 and 11

    func testRedemptionReservesThenDebitsThenFulfills() async throws {
        let riley = try await signIn("Riley")
        let reward = try await service.rewards().first { $0.name == "Choose family dinner" }!
        let start = try await service.walletSummary(memberID: riley.id)

        let request = try await service.requestRedemption(rewardID: reward.id, expectedCost: reward.cost, idempotencyKey: "q1")
        _ = try await service.requestRedemption(rewardID: reward.id, expectedCost: reward.cost, idempotencyKey: "q1")
        let reserved = try await service.walletSummary(memberID: riley.id)
        XCTAssertEqual(reserved.reserved, start.reserved + 300)
        XCTAssertEqual(reserved.available, start.available - 300)
        XCTAssertEqual(reserved.posted, start.posted)

        try await signIn("Jordan")
        let approved = try await service.reviewRedemption(id: request.id, approve: true, note: nil, expectedVersion: request.version, idempotencyKey: "q2")
        let fulfilled = try await service.fulfillRedemption(id: request.id, expectedVersion: approved.version, idempotencyKey: "q3")
        XCTAssertEqual(fulfilled.status, .fulfilled)

        try await signIn("Riley")
        let end = try await service.walletSummary(memberID: riley.id)
        XCTAssertEqual(end.reserved, start.reserved)
        XCTAssertEqual(end.posted, start.posted - 300)
        XCTAssertEqual(end.available, start.available - 300)
        XCTAssertEqual(end.lifetimeEarned, start.lifetimeEarned, "Spending never reduces lifetime earned")
    }

    func testInsufficientPointsAndAdultOnlyRewardsAreDenied() async throws {
        let sam = try await signIn("Sam")
        let visible = try await service.rewards()
        XCTAssertFalse(visible.contains { $0.adultsOnly }, "Adult rewards never reach child profiles")
        let outing = try XCTUnwrap(visible.first { $0.name == "Family entertainment outing" })
        await assertCode("INSUFFICIENT_POINTS") {
            _ = try await self.service.requestRedemption(rewardID: outing.id, expectedCost: outing.cost, idempotencyKey: "x")
        }
        try await signIn("Alex")
        let golf = try await service.rewards().first { $0.adultsOnly }!
        try await service.signIn(memberID: sam.id)
        await assertCode("NOT_FOUND") {
            _ = try await self.service.requestRedemption(rewardID: UUID(), expectedCost: 1, idempotencyKey: "y")
        }
        await assertCode("FORBIDDEN") {
            _ = try await self.service.requestRedemption(rewardID: golf.id, expectedCost: golf.cost, idempotencyKey: "z")
        }
    }

    func testSimultaneousRequestsCannotOverspend() async throws {
        let sam = try await signIn("Sam")
        let wallet = try await service.walletSummary(memberID: sam.id)
        let reward = try await service.rewards().first { $0.name == "Extra 30 minutes gaming" }!
        let affordable = wallet.available / reward.cost
        let attempts = affordable + 3
        let service = self.service!
        let results = await withTaskGroup(of: Bool.self) { group in
            for i in 0..<attempts {
                group.addTask {
                    (try? await service.requestRedemption(rewardID: reward.id, expectedCost: reward.cost, idempotencyKey: "k\(i)")) != nil
                }
            }
            var successes = 0
            for await ok in group where ok { successes += 1 }
            return successes
        }
        XCTAssertEqual(results, affordable)
        let after = try await service.walletSummary(memberID: sam.id)
        XCTAssertGreaterThanOrEqual(after.available, 0)
    }

    func testCancelReleasesOnceAndRefundCreditsOnce() async throws {
        let riley = try await signIn("Riley")
        let reward = try await service.rewards().first { $0.name == "Extra hour phone time" }!
        let start = try await service.walletSummary(memberID: riley.id)
        let request = try await service.requestRedemption(rewardID: reward.id, expectedCost: reward.cost, idempotencyKey: "a")
        let canceled = try await service.cancelRedemption(id: request.id, expectedVersion: request.version, idempotencyKey: "b")
        _ = try await service.cancelRedemption(id: request.id, expectedVersion: request.version, idempotencyKey: "b")
        await assertCode("CONFLICT") {
            _ = try await self.service.cancelRedemption(id: request.id, expectedVersion: canceled.version, idempotencyKey: "c")
        }
        let afterCancel = try await service.walletSummary(memberID: riley.id)
        XCTAssertEqual(afterCancel, start)

        let second = try await service.requestRedemption(rewardID: reward.id, expectedCost: reward.cost, idempotencyKey: "d")
        try await signIn("Alex")
        let approved = try await service.reviewRedemption(id: second.id, approve: true, note: nil, expectedVersion: second.version, idempotencyKey: "e")
        let refunded = try await service.refundRedemption(id: second.id, reason: "Rained out", expectedVersion: approved.version, idempotencyKey: "f")
        await assertCode("CONFLICT") {
            _ = try await self.service.refundRedemption(id: second.id, reason: "again", expectedVersion: refunded.version, idempotencyKey: "g")
        }
        let end = try await service.walletSummary(memberID: riley.id)
        XCTAssertEqual(end.available, start.available)
    }

    func testCostChangeAfterBrowsingIsAConflict() async throws {
        try await signIn("Alex")
        var reward = try await service.rewards().first { $0.name == "Afternoon hobby time" }!
        let oldCost = reward.cost
        reward.cost = 600
        _ = try await service.saveReward(reward)
        await assertCode("CONFLICT") {
            _ = try await self.service.requestRedemption(rewardID: reward.id, expectedCost: oldCost, idempotencyKey: "a")
        }
    }

    func testReusedKeyWithDifferentBodyIsRejected() async throws {
        let riley = try await signIn("Riley")
        let rewards = try await service.rewards()
        _ = try await service.requestRedemption(rewardID: rewards[0].id, expectedCost: rewards[0].cost, idempotencyKey: "same")
        await assertCode("VALIDATION") {
            _ = try await self.service.requestRedemption(rewardID: rewards[1].id, expectedCost: rewards[1].cost, idempotencyKey: "same")
        }
        _ = riley
    }

    // MARK: Team (section 07)

    func testChildProfileRequiresConsentAndInvitesNeedValidEmail() async throws {
        try await signIn("Alex")
        await assertCode("VALIDATION") {
            _ = try await self.service.addChildProfile(displayName: "Kai", ageBand: .under8, guardianConsent: false)
        }
        let kai = try await service.addChildProfile(displayName: "Kai", ageBand: .under8, guardianConsent: true)
        XCTAssertEqual(kai.guardianIDs, [member("Alex").id])
        await assertCode("VALIDATION") { _ = try await self.service.inviteAdult(email: "not-an-email", role: .adult) }
        _ = try await service.inviteAdult(email: "Grandparent@Example.com", role: .adult)
        await assertCode("CONFLICT") { _ = try await self.service.inviteAdult(email: "grandparent@example.com", role: .adult) }
    }

    func testRemovedMemberLosesAccess() async throws {
        try await signIn("Alex")
        try await service.removeMember(id: member("Riley").id)
        await assertCode("UNAUTHENTICATED") { _ = try await self.service.signIn(memberID: self.member("Riley").id) }
    }

    func testRewardPacksAreRefusedOutsideEnabledCoupleBoards() async throws {
        try await signIn("Alex")
        var reward = Reward(householdID: UUID(), name: "Pack reward", category: .custom, cost: 100)
        reward.pack = .couplesAfterDark
        await assertCode("FORBIDDEN") { _ = try await self.service.saveReward(reward) }
    }

    func testPartnerCannotRedeemTheirOwnOffer() async throws {
        let alex = try await signIn("Alex")
        var offer = Reward(householdID: UUID(), name: "Breakfast in bed", category: .custom, cost: 100)
        offer.offeredByMemberID = alex.id
        let saved = try await service.saveReward(offer)
        await assertCode("FORBIDDEN") {
            _ = try await self.service.requestRedemption(rewardID: saved.id, expectedCost: saved.cost, idempotencyKey: "own")
        }
        try await signIn("Jordan")
        _ = try await service.requestRedemption(rewardID: saved.id, expectedCost: saved.cost, idempotencyKey: "partner")
    }

    func testGoalCalculatorMatchesBlueprintExample() {
        let estimate = GoalEstimate.calculate(available: 1_200, target: 3_000, weeklyRate: 350)
        XCTAssertEqual(estimate.remaining, 1_800)
        XCTAssertEqual(estimate.estimatedWeeks, 6)
        XCTAssertNil(GoalEstimate.calculate(available: 0, target: 100, weeklyRate: 0).estimatedWeeks)
        XCTAssertEqual(GoalEstimate.calculate(available: 500, target: 100, weeklyRate: 0).progress, 1)
    }

    // MARK: Helpers

    private func assertCode(_ code: String, file: StaticString = #filePath, line: UInt = #line,
                            _ body: () async throws -> Void) async {
        do {
            try await body()
            XCTFail("Expected \(code)", file: file, line: line)
        } catch let error as ChoreScoreError {
            XCTAssertEqual(error.code, code, "\(error)", file: file, line: line)
        } catch {
            XCTFail("Unexpected \(error)", file: file, line: line)
        }
    }
}
