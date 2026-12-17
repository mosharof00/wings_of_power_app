# T-GAME-016 — Live-game gaps: app side

**Status:** done
**Pair:** `wings_of_power_backend/docs/tasks/T-BE-043.md`
**Phase:** 3
**Depends on:** T-BE-043
**Decision:** D74 (contract rows in `docs/REALTIME.md`)

## Goal

The app reads the new and changed live-game events from T-BE-043 correctly. No new screens: the designs already cover each state.

## In scope

- `match:peer_left`: parse `reason` (`LEFT` / `DISCONNECTED`). The banner stays as designed ("Player Left!").
- `round:answer_result`: parse `timedOut`. A timed-out miss shows as a wrong answer, then the steal opens as today.
- **Q2 Defense:** results now come only to the submitter, after everyone answers.
  - After submitting, `round:waiting` shows the "Waiting for your classmates" card (`design/screens/game/round_2/q2_free_text_submitted.png`).
  - The player's own result shows the kindness celebration.
  - A player who hasn't submitted yet is never moved off the text box by someone else's event.
- `match:finished`: parse `players[]` into the finished model (per-player kindness). Don't add UI; the result designs show team totals only.
- Unit tests for the parsing and the Q2 flow.

## Out of scope

- New result or banner screens.
- Server changes (T-BE-043).

## Allowed files

- `wings_of_power_app/lib/app/modules/game/**`
- `wings_of_power_app/lib/app/data/models/game_match.dart`
- `wings_of_power_app/lib/app/data/services/game_socket_service.dart`
- `wings_of_power_app/test/game_live_gaps_test.dart` (new)
- This task file

## Done when

- `flutter analyze`, `flutter test`, `flutter build apk --debug` pass.
- A practice match on the simulator plays through Q2 with the celebration and reaches the final results.
- Status and Notes updated.

## Notes

- 2026-12-17, built against T-BE-043 (D74).
  - Parsing:
    - `GamePeerLeftEvent.reason` / `isDisconnected` (the banner text is unchanged)
    - `GameAnswerResultEvent.timedOut`
    - `GameMatchFinishedEvent.players` (`GameMatchPlayerKindness`) with `kindnessFor(userId)`. The team `kindness` map is still read as before. No new UI.
  - `GameSocketService`: the `round:waiting` and `round:answer_result` handlers are now public (`handleWaiting`, `handleAnswerResult`), so tests can drive the real streams. Behaviour is unchanged.
  - **Found on the simulator, then fixed:**
    - The Q2 result now arrives once everyone has answered, and the server opens the Defense shot right after it. So the shootout screen replaced the Q2 view, and the "+50 Kindness Points" card was never seen.
    - Practice already behaved this way before D74, because the shot opened right away there too. In multiplayer, the card used to show during the wait.
    - Fix: `game_match_hold_view.dart` keeps `GameKindnessCelebrationDialog` on top of `SingleShotCourtView` in Q2 until the child taps Continue (`onPlayTheShootTap`). The shot timer runs underneath, the same as in the old multiplayer flow.
  - The Q2 waiting card ("Waiting for your classmates") already came from `round:waiting`. The controller's `isMine` check already kept other players' results away. Neither needed code changes.
- Tests: new `test/game_live_gaps_test.dart`, 8 tests:
  - 4 parsing tests (peer_left reasons; timed-out miss; `players` + team map; old payload with no `players`)
  - 3 controller tests (Q2 waiting → own result opens the celebration; another player's result doesn't; a Q1 timed-out miss shows as a wrong answer)
  - 1 widget test on the real hold view (card over the court until Continue; ignores only RenderFlex overflow from the test font)
- **Simulator (iPhone 18 Pro Max, local backend with T-BE-043, temporary 5 s timers):**
  - Run 1, a full practice match:
    - The Q2 answer got its private result about 1 s later (+50).
    - The bot's team also got 50 kindness, because the bot answered as soon as the human finished.
    - The final results arrived with `players = [Active Alex: 50]` (bot left out), and the team map was unchanged.
    - The DB showed the Q2 shot that timed out saved as a miss (0 XP), the bot's Q2 answer with no ledger row, and one ledger row for the student.
  - Run 2, after the fix: the +50 card showed over the Defense shot, and Continue revealed the court.
  - The harness, timers, eligibility, quiz attempt and all game and ledger rows were removed afterwards. The dev DB is back to its seed state: 4 users, 0 matches, 0 ledger rows, eligibility 2/6/70.
- Validation: `flutter analyze` ✅ · `flutter test` ✅ 55 · `flutter build apk --debug` ✅.
