# Roadmap

| Phase | Scope | Status |
|-------|-------|--------|
| M1 | iOS P0 loop on demo data (this build) | Built and tested on Xcode 27.2, 2026-11-29 |
| M2 | Supabase backend: auth (Apple/email), RLS, ledger RPCs, real sync across devices | Next |
| M3 | Couples mode (below), push notifications, account deletion flow | After M2 |
| M4 | Web portal and public site, P1 gamification (streaks, badges, goals) | Later |
| M5 | ScorePlus and partner offers (feature-flagged) | Later |

## Couples mode (requested by Kevin, 2026-11-29)

Positioning: *More teamwork. More time for what you love.* Both partners take on the house projects and both
get to cash in.

**How it works**
- A couple board has two equal co-admins. Neither partner is the default manager (blueprint section 07).
- Each partner earns points from tasks and offers rewards to the other: a round of golf, a date night they plan,
  breakfast in bed, a massage, a guys' or girls' night out. These are **partner offers**: the partner who offers
  a reward approves and fulfills it, and can't redeem their own offer.
- Partners can write their own private rewards. Custom rewards stay on that board and are never used for
  analytics or ads.

**Opt-in "After Dark" pack**
- Off by default. Either partner can turn it on from Settings, and it only appears on couple boards. It can never
  be enabled on a board that has child profiles, and its rewards are adults-only.
- Built-in wording is playful and suggestive, not explicit (for example "Your pick tonight", "Rain check for
  something fun", "Lights out early"). This keeps the App Store rating at 12+ rather than 17+. Partners' own custom
  rewards can say whatever they like, privately.
- **Rewards are offers, never obligations.** A partner can always decline or reschedule a request at no cost, and
  declining releases the points. Nothing in the app frames intimacy as owed or as payment. The blueprint requires
  this (sections 02, 11 and 24), and App Review and partners expect it.
- Lock-screen notifications never show reward names (already the default, section 12).

**Already in the model** (`packages/ChoreScoreKit`)
- `HouseholdMode.couple`, `Household.enabledPacks`, `ContentPack.couplesAfterDark` (couple boards only).
- `Reward.pack` (pack rewards are adults-only and hidden unless the pack is on) and `Reward.offeredByMemberID`
  (partner offers; the offering partner can't redeem their own).
- Tests: packs are refused outside enabled couple boards; a partner can't redeem their own offer.

**Still to build in M3**: pack toggle in Settings, partner-offer editor, couples starter rewards and pack copy,
"offered to you" approval routing, and couples onboarding copy.

## Creative messaging for couples

- Headline: *More teamwork. More time for what you love.*
- Campaign lines: *Less nagging. More winning.* · *Honey-do, meet honey-earned.* · *Score big. Live bigger.*
- Show both partners earning and both redeeming. Don't give tasks or rewards a gender by default.
