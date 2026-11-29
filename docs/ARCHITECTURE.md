# Architecture (milestone 1: iOS on demo data)

Traceability: blueprint sections 07 to 14, 20, 23 and 27.

## Layers

```
SwiftUI views ──> AppModel (@Observable, MainActor) ──> ChoreScoreService (protocol)
                                                          ├─ InMemoryChoreScoreService (today, demo)
                                                          └─ SupabaseChoreScoreService (next)
```

- Views never edit balances. Every mutation goes through `AppModel.perform`, which calls the service and then
  re-fetches authoritative state, so points only change on screen after the service confirms.
- The service derives the actor from the session. Clients never send an actor ID or a balance.
- `InMemoryChoreScoreService` is an `actor`, so each operation runs to completion before the next. That mirrors the
  database transaction plus wallet lock the Supabase functions will use.

## Rules the demo backend enforces (and Supabase must too)

- **Permissions** (`Permissions.swift`): the section 07 matrix. Children can never approve, administer, or see
  adults-only rewards. Other households' IDs return `NOT_FOUND`, never `FORBIDDEN`, so nothing leaks.
- **Task states**: assigned → submitted → approved (terminal) or returned → resubmitted. Canceled is admin-only from
  open states. Each occurrence snapshots title, points and policy. Versions reject stale writes with `CONFLICT`.
- **Recurrence**: occurrences are keyed by assignment and local date in the household time zone, so generating the
  same window twice never duplicates.
- **Ledger**: append-only `PointEvent`s with a unique source per event (`award:<occurrence>`, `reserve:<redemption>`,
  ...). Available = posted − reserved and can never go negative. Pending comes from submitted tasks, not the ledger.
  Lifetime earned counts only earning events, so spending never lowers it.
- **Redemptions**: request reserves points (and stock); approve debits and releases in one event; decline/cancel
  release once; refund credits once.
- **Idempotency**: every mutation takes a key scoped to actor + operation. A retry returns the original result; reusing
  a key with a different body is rejected.

## Tests

`packages/ChoreScoreKit/Tests` covers the section 09 to 11 acceptance criteria and the section 27 table where it applies
to a single device: double approval, concurrent reward requests, returned and resubmitted tasks, cross-household access,
child admin attempts, stale versions, cancel and refund once, cost change conflicts, and the goal calculator example.
