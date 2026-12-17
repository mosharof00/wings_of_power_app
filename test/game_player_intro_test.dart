import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:wings_of_power_app/app/data/models/game_match.dart';
import 'package:wings_of_power_app/app/data/services/game_socket_service.dart';
import 'package:wings_of_power_app/app/modules/game/controllers/game_play_controller.dart';
import 'package:wings_of_power_app/app/modules/game/models/game_player_intro.dart';
import 'package:wings_of_power_app/app/modules/game/services/intro_announcer.dart';
import 'package:wings_of_power_app/app/modules/game/views/widgets/game_player_intro_overlay.dart';

const _matchId = 'm-intro';

/// `match:intro` as the backend sends it (REALTIME.md, D73).
Map<String, dynamic> _introJson({
  String matchId = _matchId,
  int cardMs = 1000,
  DateTime? serverNow,
  List<Map<String, dynamic>>? order,
}) {
  final now = serverNow ?? DateTime.now();
  final players =
      order ??
      [
        {'userId': 'u-alex', 'nickname': 'Alex', 'jerseyNumber': 1},
        {'userId': 'u-casey', 'nickname': 'Casey', 'jerseyNumber': 2},
      ];
  return {
    'matchId': matchId,
    'order': players,
    'cardMs': cardMs,
    'deadlineAt': now
        .add(Duration(milliseconds: cardMs * players.length))
        .toIso8601String(),
    'serverNow': now.toIso8601String(),
  };
}

class _RecordingAnnouncer implements IntroAnnouncer {
  final calls = <int?>[];
  bool disposed = false;

  @override
  Future<void> announce(int? jerseyNumber) async => calls.add(jerseyNumber);

  @override
  void dispose() => disposed = true;
}

void main() {
  group('GamePlayerIntroEvent', () {
    test('parses the payload and times each card from the server clock', () {
      final start = DateTime.utc(2026, 12, 17, 10);
      final intro = GamePlayerIntroEvent.tryParse(
        _introJson(serverNow: start, cardMs: 2000),
      )!;

      expect(intro.matchId, _matchId);
      expect(intro.order.map((p) => p.jerseyNumber), [1, 2]);
      expect(intro.order.first.nickname, 'Alex');
      expect(intro.startsAt, start);
      expect(intro.cardIndexAt(start), 0);
      expect(intro.cardIndexAt(start.add(const Duration(milliseconds: 1999))), 0);
      expect(intro.cardIndexAt(start.add(const Duration(milliseconds: 2000))), 1);
      // Clamped: before the start and after the deadline.
      expect(intro.cardIndexAt(start.subtract(const Duration(seconds: 5))), 0);
      expect(intro.cardIndexAt(start.add(const Duration(seconds: 30))), 1);
    });

    test('a player without a number keeps null; bad payloads are rejected', () {
      final intro = GamePlayerIntroEvent.tryParse(
        _introJson(
          order: [
            {'userId': 'u-x', 'nickname': 'Sam'},
          ],
        ),
      )!;
      expect(intro.order.single.jerseyNumber, isNull);
      expect(GamePlayerIntroEvent.tryParse('nope'), isNull);
      expect(GamePlayerIntroEvent.tryParse({'matchId': 'x'}), isNull);
    });
  });

  test('GameSocketService.handlePlayerIntro stores and streams the intro', () async {
    final service = GameSocketService();
    final received = <GamePlayerIntroEvent>[];
    final sub = service.onPlayerIntro.listen(received.add);

    service.handlePlayerIntro('garbage');
    service.handlePlayerIntro(_introJson());
    await Future<void>.delayed(Duration.zero);

    expect(received, hasLength(1));
    expect(service.latestPlayerIntro.value?.order, hasLength(2));
    await sub.cancel();
  });

  test('without bundled clips the announcer stays silent', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final announcer = AssetIntroAnnouncer();
    expect(await announcer.clipFor(1), isNull);
    expect(await announcer.clipFor(null), isNull);
    await announcer.announce(1); // no clip, no player, no throw
    announcer.dispose();
  });

  group('GamePlayController player intro (D73)', () {
    late GameSocketService service;
    late _RecordingAnnouncer announcer;

    GamePlayController putController() => Get.put(
      GamePlayController(
        initialSnapshot: const GameMatchSnapshot(
          matchId: _matchId,
          mode: 'ONE_V_ONE',
          phase: 'COUNTDOWN',
        ),
        currentUserId: 'u-alex',
        socketService: service,
        introAnnouncer: announcer,
      ),
    );

    setUp(() {
      Get.testMode = true;
      service = GameSocketService();
      announcer = _RecordingAnnouncer();
    });

    tearDown(Get.reset);

    testWidgets('shows each card in order, announces each number once, then hands over to the countdown', (
      tester,
    ) async {
      final controller = putController();
      expect(controller.phase.value, GamePhase.countdown);

      final json = _introJson(cardMs: 300);
      service.handlePlayerIntro(json);
      await tester.pump();
      expect(controller.phase.value, GamePhase.intro);
      expect(controller.introCardIndex.value, 0);
      expect(announcer.calls, [1]);

      // Cards follow the real (server) clock: let real time pass, then let
      // the fake ticker run.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 350)),
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(controller.introCardIndex.value, 1);
      expect(announcer.calls, [1, 2]);

      // The same intro again (reconnect snapshot: same deadline, fresh
      // serverNow) keeps the current card and doesn't announce again.
      service.handlePlayerIntro({
        ...json,
        'serverNow': DateTime.now().toIso8601String(),
      });
      await tester.pump(const Duration(milliseconds: 150));
      expect(controller.introCardIndex.value, 1);
      expect(announcer.calls, [1, 2]);

      service.handleCountdown({
        'matchId': _matchId,
        'deadlineAt': DateTime.now()
            .add(const Duration(seconds: 3))
            .toIso8601String(),
        'value': 3,
      });
      await tester.pump();
      expect(controller.phase.value, GamePhase.countdown);
      expect(controller.playerIntro.value, isNull);

      await Get.delete<GamePlayController>();
      expect(announcer.disposed, isTrue);
    });

    testWidgets('an intro that arrived before the play screen opened still shows', (
      tester,
    ) async {
      // The waiting room enters the match on match:intro; the event is
      // already in latestPlayerIntro when the play screen starts.
      service.handlePlayerIntro(_introJson());
      final controller = putController();
      await tester.pump();

      expect(controller.phase.value, GamePhase.intro);
      expect(controller.playerIntro.value?.order.first.nickname, 'Alex');

      await Get.delete<GamePlayController>();
    });

    testWidgets('ignores an intro for another match or one that already ended', (
      tester,
    ) async {
      final controller = putController();

      service.handlePlayerIntro(_introJson(matchId: 'other'));
      // Server says: it's now, and the intro ended a second ago.
      service.handlePlayerIntro({
        ..._introJson(),
        'deadlineAt': DateTime.now()
            .subtract(const Duration(seconds: 1))
            .toIso8601String(),
      });
      await tester.pump();

      expect(controller.phase.value, GamePhase.countdown);
      expect(announcer.calls, isEmpty);

      await Get.delete<GamePlayController>();
    });
  });

  group('GamePlayerIntroOverlay', () {
    Future<void> pumpCard(WidgetTester tester, Map<String, dynamic> json) {
      return tester.pumpWidget(
        ScreenUtilInit(
          designSize: const Size(375, 812),
          builder: (_, _) => MaterialApp(
            home: Stack(
              children: [
                GamePlayerIntroOverlay(
                  intro: GamePlayerIntroEvent.tryParse(json)!,
                  index: 0,
                ),
              ],
            ),
          ),
        ),
      );
    }

    testWidgets('shows "Number {n}" and the nickname', (tester) async {
      await pumpCard(tester, _introJson());
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Number 1'), findsOneWidget);
      expect(find.text('Alex'), findsOneWidget);
    });

    testWidgets('a player without a number shows the nickname only', (
      tester,
    ) async {
      await pumpCard(
        tester,
        _introJson(
          order: [
            {'userId': 'u-x', 'nickname': 'Sam'},
          ],
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('Number'), findsNothing);
      expect(find.text('Sam'), findsOneWidget);
    });
  });
}
