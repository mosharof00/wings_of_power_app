# T-GAME-014 — Show badges earned in a match

**Status:** done
**Pair:** `wings_of_power_backend/docs/tasks/T-BE-038.md` (sends `badge:earned`)
**Phase:** 3
**Depends on:** T-BE-038
**Decision:** D72 (D70 for the server side)

## Goal

When the server sends `badge:earned` after `match:finished`, the student sees each new badge on the final results screen. Today the app ignores the event, so badges earned in a match only show up later on the Badges tab.

## In scope

- `GameSocketService` listens for `badge:earned` (REALTIME.md: `{ badges[{id, code, name, artUrl}], source: "GAME", matchId }`) and exposes it as an `onBadgeEarned` stream, like the other game events.
- `GamePlayController`:
  - queues the badges for its own match only; ignores another `matchId`, and dedupes by badge id
  - starts showing them about 2.5 s after `matchFinished` is set, one card at a time
  - if Back to Lobby is tapped first, shows the cards still waiting, then leaves
- Card: the existing `showBadgeNotificationDialog` (student `badge_unlock_notification` design). It now returns its `Future` so cards can follow one another.
- Unit tests: payload parsing, the service stream, ignoring other matches, dedupe, the reveal delay, and flushing on leave.

## Out of scope

- New artwork or a game-specific badge screen.
- Quiz badges; they already show through the quiz result.
- A notifications inbox.
- Forcing a Badges tab refresh; the tab reloads when opened.

## Allowed files

- `wings_of_power_app/lib/app/data/services/game_socket_service.dart`
- `wings_of_power_app/lib/app/modules/game/**`
- `wings_of_power_app/lib/app/modules/achievements/views/widgets/badge_unlock_dialog.dart` (return type only)
- `wings_of_power_app/test/game_badge_earned_test.dart` (new)
- `docs/DECISIONS.md` (D72)
- This task file

## Manual test

1. Use a student one game away from a game-driven badge, e.g. `kindness_champion` at its kindness threshold. Play a practice match to the end. The final results show, then the "{Badge}!" card appears; "Awesome!" closes it. The Badges tab shows it earned.
2. Same setup, but tap Back to Lobby straight away. The card shows first, then the lobby.
3. Play a match that earns no badge. No card shows.

## Done when

- `flutter analyze` and `flutter test` pass. Debug build passes.
- Status and Notes updated.

## Notes

- 2026-12-15:
  - New `lib/app/modules/game/models/game_badge_earned.dart`. It parses the payload through `BadgeModel.fromJson`, marks each badge earned, skips entries without an id, and sets the D72 default description.
  - `GameSocketService`: `badge:earned` → public `handleBadgeEarned` → `onBadgeEarned` stream. Empty or malformed payloads are dropped, and the stream is closed in `onClose`.
  - `GamePlayController` takes optional `badgePresenter` and `badgeRevealDelay` (default 2.5 s) constructor parameters, for tests.
    - An `ever(matchFinished)` worker starts the reveal timer.
    - Badges for another `matchId` and repeated badge ids are ignored.
    - Cards show one after another; a badge that arrives after the reveal shows at once.
    - `onBackToLobby` is now `Future<void>`. It cancels the timer, shows the cards still waiting, then disconnects and returns to the lobby. Its only caller (`championship_round_complete_view.dart`) already uses `() => controller.onBackToLobby()`.
    - The worker and timer are disposed in `onClose`.
  - `showBadgeNotificationDialog` returns its `Future<void>` (was `void`). It had no other callers.
  - The payload was checked against the server emit in `wings_of_power_backend/src/modules/game/game.gateway.ts` (`{id, code, name, artUrl}`, `source`, `matchId`).
- Validation: `flutter analyze` ✅ no issues · `flutter test` ✅ 33 tests (4 new in `test/game_badge_earned_test.dart`) · `flutter build apk --debug` ✅. The Kotlin plugin warning is unchanged.
- **Simulator run, 2026-12-15** (iPhone 17 Pro Max simulator, local backend on :6001, dev DB):
  - Driven by a temporary `integration_test` harness, removed afterwards and not committed. It runs the real app, logs `student.active` in through the API, opens the game tab, calls `startPractice()` (the same call the long-press practice menu makes), taps Play Now and Start Game, then stays idle.
  - Temporary test setup, all undone afterwards:
    - eligibility rules set to 0/0/0, plus one completed chapter quiz attempt
    - 6–9 timers at their minimums
    - Kindness Champion criteria set to `{"kindness_points": 0}`
    - after cleanup the dev DB was back to its starting counts: 4 users, 0 matches, badges, notifications and timer rows; eligibility 2/6/70; criteria `{}`
  - Script step 1 ✅, two full practice matches of about 3 min each:
    - final results showed first (`matchFinished` set, Kindness Champion queued from the real `badge:earned`)
    - about 2.5 s later the "Kindness Champion!" card rendered with the badge art, "You earned this badge in the Game Show!" and Awesome!
    - Awesome! closed it and the results screen returned
  - Server side: match `FINISHED`; a `StudentBadge` row stamped at match end; one `BADGE_EARNED` notification with `{source: "GAME", matchId}`.
  - A first attempt was stopped early because the harness needed the tagged controller. That match ended `CANCELLED` and, as D70 says, awarded nothing.
  - Script step 2 (Back to Lobby before the delay) is covered by the unit test, not run live. Step 3 (no badge, no card) wasn't run separately; in the unit test no card shows without `badge:earned`.
