import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:wings_of_power_app/app/data/models/game_match.dart';
import 'package:wings_of_power_app/app/data/services/game_socket_service.dart';
import 'package:wings_of_power_app/app/modules/game/controllers/game_play_controller.dart';
import 'package:wings_of_power_app/app/modules/game/models/game_match_finished.dart';
import 'package:wings_of_power_app/app/modules/game/views/game_match_hold_view.dart';
import 'package:wings_of_power_app/app/modules/game/views/single_shot_court_view.dart';

/// T-GAME-016: the app side of the live-game gaps (D74, REALTIME.md).
void main() {
  group('payload parsing', () {
    test('match:peer_left carries the reason; both reasons parse', () {
      final left = GamePeerLeftEvent.fromJson({
        'userId': 'u-2',
        'nickname': 'Casey',
        'reason': 'LEFT',
      });
      final dropped = GamePeerLeftEvent.fromJson({
        'userId': 'u-2',
        'nickname': 'Casey',
        'reason': 'DISCONNECTED',
      });
      final old = GamePeerLeftEvent.fromJson({'userId': 'u-2'});

      expect(left.reason, 'LEFT');
      expect(left.isDisconnected, isFalse);
      expect(dropped.isDisconnected, isTrue);
      expect(old.reason, isNull);
      expect(dropped.toJson()['reason'], 'DISCONNECTED');
    });

    test('round:answer_result marks a timed-out miss', () {
      final miss = GameAnswerResultEvent.fromJson({
        'roundId': 'r-1',
        'userId': 'u-1',
        'participantId': 'p-1',
        'correct': false,
        'scores': <String, dynamic>{},
        'kindnessDelta': 0,
        'timedOut': true,
      });
      final normal = GameAnswerResultEvent.fromJson({
        'roundId': 'r-1',
        'correct': false,
      });

      expect(miss.timedOut, isTrue);
      expect(miss.correct, isFalse);
      expect(normal.timedOut, isFalse);
    });

    test('match:finished keeps the team kindness map and adds each player', () {
      final finished = GameMatchFinishedEvent.fromJson({
        'matchId': 'm-1',
        'winnerTeamId': 't-a',
        'scores': {
          't-a': {'xp': 2, 'baskets': 1, 'scoreVs': 3},
          't-b': {'xp': 0, 'baskets': 0, 'scoreVs': 0},
        },
        'kindness': {'t-a': 100, 't-b': 50},
        'players': [
          {
            'participantId': 'p-1',
            'userId': 'u-1',
            'nickname': 'Alex',
            'avatarUrl': null,
            'teamId': 't-a',
            'kindness': 50,
          },
          {
            'participantId': 'p-2',
            'userId': 'u-2',
            'nickname': 'Casey',
            'teamId': 't-b',
            'kindness': 0,
          },
          'not a player',
        ],
      }, const [
        GameMatchTeam(id: 't-a', label: 'Team A'),
        GameMatchTeam(id: 't-b', label: 'Team B'),
      ]);

      expect(finished.teamA?.coins, 100);
      expect(finished.teamB?.coins, 50);
      expect(finished.players.map((p) => p.nickname), ['Alex', 'Casey']);
      expect(finished.kindnessFor('u-1'), 50);
      expect(finished.kindnessFor('u-2'), 0);
      expect(finished.kindnessFor('bot'), isNull);
      expect(finished.toJson()['players'], hasLength(2));
    });

    test('an older match:finished without players still parses', () {
      final finished = GameMatchFinishedEvent.fromJson({
        'matchId': 'm-1',
        'winnerTeamId': null,
        'kindness': {'t-a': 50},
      });
      expect(finished.players, isEmpty);
      expect(finished.kindnessFor('u-1'), isNull);
    });
  });

  group('GamePlayController live events', () {
    late GameSocketService service;

    GamePlayController putController({String roundType = 'Q2_DEFENSE'}) =>
        Get.put(
          GamePlayController(
            initialSnapshot: GameMatchSnapshot(
              matchId: 'm-1',
              mode: 'ONE_V_ONE',
              phase: 'PLAYING',
              roundType: roundType,
            ),
            currentUserId: 'u-1',
            socketService: service,
          ),
          tag: 'm-1',
        );

    setUp(() {
      Get.testMode = true;
      service = GameSocketService();
    });

    tearDown(Get.reset);

    testWidgets(
      'Q2: round:waiting shows the waiting card, then the private result shows the celebration',
      (tester) async {
        final controller = putController();
        await tester.pump();
        expect(controller.isQ2Defense, isTrue);

        service.handleWaiting({'roundId': 'r-q2', 'reason': 'OPPONENT'});
        await tester.pump();
        expect(controller.isWaitingOthers.value, isTrue);
        expect(controller.showKindnessCelebration.value, isFalse);

        service.handleAnswerResult({
          'roundId': 'r-q2',
          'userId': 'u-1',
          'participantId': 'p-1',
          'correct': true,
          'scores': <String, dynamic>{},
          'kindnessDelta': 50,
        });
        await tester.pump();
        expect(controller.showKindnessCelebration.value, isTrue);
        expect(controller.kindnessAwarded.value, 50);

        await Get.delete<GamePlayController>(tag: 'm-1');
      },
    );

    testWidgets(
      'Q2: another player\'s result never opens this player\'s celebration',
      (tester) async {
        final controller = putController();
        await tester.pump();

        service.handleAnswerResult({
          'roundId': 'r-q2',
          'userId': 'u-2',
          'participantId': 'p-2',
          'correct': true,
          'scores': <String, dynamic>{},
          'kindnessDelta': 50,
        });
        await tester.pump();
        expect(controller.showKindnessCelebration.value, isFalse);
        expect(controller.kindnessAwarded.value, 0);

        await Get.delete<GamePlayController>(tag: 'm-1');
      },
    );

    testWidgets('Q1: a timed-out miss shows as a wrong answer', (tester) async {
      final controller = putController(roundType: 'Q1_WARMUP');
      await tester.pump();

      service.handleAnswerResult({
        'roundId': 'r-q1',
        'userId': 'u-2',
        'participantId': 'p-2',
        'correct': false,
        'scores': <String, dynamic>{},
        'kindnessDelta': 0,
        'timedOut': true,
      });
      await tester.pump();

      expect(controller.questionSubPhase.value, QuestionSubPhase.answerResult);
      expect(controller.answerResult.value?.correct, isFalse);
      expect(controller.answerResult.value?.timedOut, isTrue);
      expect(controller.showKindnessCelebration.value, isFalse);

      await Get.delete<GamePlayController>(tag: 'm-1');
    });
  });
  testWidgets(
    'Q2: the kindness card stays on top of the Defense shot until Continue',
    (tester) async {
      Get.testMode = true;
      addTearDown(Get.reset);
      // The test font draws each glyph a full em wide, so fixed labels
      // overflow in tests only; only RenderFlex overflow is ignored.
      final original = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.exceptionAsString().contains('A RenderFlex overflowed')) {
          return;
        }
        original?.call(details);
      };
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final service = Get.put(GameSocketService());

      await tester.pumpWidget(
        ScreenUtilInit(
          designSize: const Size(375, 812),
          minTextAdapt: true,
          splitScreenMode: true,
          builder: (_, _) => GetMaterialApp(
            home: GameMatchHoldView(
              snapshot: const GameMatchSnapshot(
                matchId: 'm-q2',
                mode: 'SINGLE',
                phase: 'PLAYING',
                roundType: 'Q2_DEFENSE',
              ),
              currentUserId: 'u-1',
              currentUserNickname: 'Alex',
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      final controller = Get.find<GamePlayController>(tag: 'm-q2');
      service.handleAnswerResult({
        'roundId': 'r-q2',
        'userId': 'u-1',
        'participantId': 'p-1',
        'correct': true,
        'scores': <String, dynamic>{},
        'kindnessDelta': 50,
      });
      controller.phase.value = GamePhase.shootout;
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Congratulations!'), findsOneWidget);
      expect(find.text('+50'), findsOneWidget);
      expect(find.byType(SingleShotCourtView), findsOneWidget);

      await tester.tap(find.text('Continue'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Congratulations!'), findsNothing);
      expect(find.byType(SingleShotCourtView), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      FlutterError.onError = original;
    },
  );
}
