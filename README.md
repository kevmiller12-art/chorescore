# Chore Score

**Do more. Earn more. Live more.** A rewards platform powered by real-life accomplishments.

This repository follows the *Chore Score Master Brand and Product Blueprint v1.0* (November 2026).
The native iOS app runs the full P0 loop
(assign → submit → approve → points → request reward → reserve → approve/debit → fulfill)
on sample data, or on a live Supabase backend with real accounts and syncing.
The web portal comes next.

## Layout

| Path | What it is |
|------|------------|
| `apps/ios/` | SwiftUI app (iOS 17+). Xcode project is generated from `project.yml`. |
| `packages/ChoreScoreKit/` | Domain models, permissions, the `ChoreScoreService` boundary, the in-memory demo backend, and tests. |
| `packages/ChoreScoreSupabase/` | The live backend: `ChoreScoreService` on Supabase (email code sign-in, child device pairing). |
| `supabase/` | Database migrations (schema, row-level security, RPCs) and SQL tests. |
| `packages/design-tokens/` | Canonical brand tokens shared by iOS and (later) web. |
| `docs/` | Architecture, roadmap (including couples mode) and decision log. |

## Run it (Mac with Xcode 15 or newer)

```sh
# 1. Domain tests (no simulator needed)
cd packages/ChoreScoreKit && swift test

# 2. Generate the Xcode project and open it
brew install xcodegen      # once
cd ../../apps/ios && xcodegen generate && open ChoreScore.xcodeproj
```

Then pick an iPhone simulator and press Run. Choose a sample profile on the welcome screen:

| Profile | Board | Role | Try this |
|---------|-------|------|----------|
| Alex | Demo Family | Owner | Approve Riley's pending dishes, add tasks and rewards, invite an adult, add a child profile |
| Jordan | Demo Family | Co-admin | Approve and fulfill reward requests |
| Riley | Demo Family | Child, 13 to 17 | Submit tasks, request a reward |
| Sam | Demo Family | Child, 8 to 12 | See a child's view: no admin controls, no adult rewards |
| Morgan | Morgan's Goals | Individual | Self-approved tasks |

Use **Settings → Switch demo profile** to move between people. Demo data lives in memory and resets on relaunch.

Command-line build and tests:

```sh
cd apps/ios
xcodebuild -scheme ChoreScore -destination 'platform=iOS Simulator,name=iPhone 16' test
```

## Status

- Built and verified: see the latest notes in `docs/DECISIONS.md`.
- Live backend: see `docs/BACKEND_SETUP.md`. Without `SupabaseConfig.plist` the app uses sample data.
- Not yet: Sign in with Apple, account deletion edge function, push notifications, web portal, P1 gamification.
- Brand assets (wordmark, icon) are provisional, as the blueprint states.
