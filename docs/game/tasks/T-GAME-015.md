# T-GAME-015 — Show only server jersey numbers

**Status:** done
**Pair:** `wings_of_power_backend/docs/tasks/T-BE-042.md`
**Phase:** 3
**Depends on:** T-BE-040, T-BE-042
**Carved out of:** T-GAME-013 (the jersey half; intro cards and audio stay there)

## Goal

The app never makes up a jersey number in a real match (T-GAME-013: "Do not invent numbers on the client"). It shows the number the server sends; if a player has none, it shows the nickname only.

## In scope

- Remove made-up numbers on live paths:
  - `waiting_room_1v1_controller.dart` `_build1v1Snapshot`: 1 / 2 / you 1
  - `waiting_room_5v5_controller.dart` `_build5v5Snapshot`: seat index + 1 / + 6 / you 1
  - `game_match_hold_view.dart`: `you?.jerseyNumber ?? 1` and `jerseyNumber ?? (isYou ? 1 : 2)`
  - `game_match.dart` `botOrOpponent` placeholder: bot #2
- `_ParticipantCard` hides the "Jersey #" pill when the number is null.
- Mock-mode fixtures (`AppConfig.useMocks`: `game_repository.dart` mocks, `GameSocketService.simulateMockMatch`) keep their numbers; they stand in for the server.
- Unit tests: `match:found` members parse `jerseyNumber`; the placeholder opponent has no number.

## Out of scope

- `match:intro`, intro cards and announcer audio (T-GAME-013, after T-BE-GAME-013).

## Allowed files

- `wings_of_power_app/lib/app/modules/game/controllers/waiting_room_1v1_controller.dart`
- `wings_of_power_app/lib/app/modules/game/controllers/waiting_room_5v5_controller.dart`
- `wings_of_power_app/lib/app/modules/game/views/game_match_hold_view.dart`
- `wings_of_power_app/lib/app/data/models/game_match.dart`
- `wings_of_power_app/test/game_jersey_numbers_test.dart` (new)
- This task file

## Done when

`flutter analyze`, `flutter test`, `flutter build apk --debug` pass. Status and Notes updated.

## Notes

- 2026-12-15:
  - Removed every made-up number on live paths:
    - the 1v1 and 5v5 fallback snapshots (used only if the countdown arrives before any snapshot)
    - the hold view's `you?.jerseyNumber ?? 1` and `?? (isYou ? 1 : 2)`
    - the `botOrOpponent` placeholder bot #2
  - `_ParticipantCard` shows the "Jersey #" pill only when the server sent a number; otherwise nickname only.
  - The only number literals left in `lib/` are mock fixtures: `GameRepository.getMockMatchSnapshot` and `GameSocketService.simulateMockMatch`, both reached only with `AppConfig.useMocks`.
  - Numbers now arrive with `match:found` for queued matches (T-BE-042), and with the snapshot for practice and reconnects.
- New `test/game_jersey_numbers_test.dart`, 5 tests:
  - `match:found` parsing with and without numbers
  - the placeholder has no number
  - the real `GameMatchHoldView` shows "Jersey #1/#2" from the server, and shows no pill when none was sent
  - The widget tests ignore only RenderFlex overflow while pumped. The test font draws each glyph a full em wide, so the fixed "BASKETBALL GAME SHOW" top-bar label overflows in tests only. This is pre-existing and unrelated.
- Validation: `flutter analyze` ✅ · `flutter test` ✅ 38 tests · `flutter build apk --debug` ✅.
- Not run live on the simulator: in practice the hold screen flashes straight into the countdown. The widget test covers the real view.
