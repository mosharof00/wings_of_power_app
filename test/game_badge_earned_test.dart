import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:wings_of_power_app/app/data/models/achievement_models.dart';
import 'package:wings_of_power_app/app/data/models/game_match.dart';
import 'package:wings_of_power_app/app/data/services/game_socket_service.dart';
import 'package:wings_of_power_app/app/modules/game/controllers/game_play_controller.dart';
import 'package:wings_of_power_app/app/modules/game/models/game_badge_earned.dart';
import 'package:wings_of_power_app/app/modules/game/models/game_match_finished.dart';
import 'package:wings_of_power_app/app/routes/app_pages.dart';

const _matchId = 'match-1';

Map<String, dynamic> _payload({
  String matchId = _matchId,
  List<Map<String, dynamic>>? badges,
}) => {
  'badges':
      badges ??
      [
        {
          'id': 'b1',
          'code': 'kindness_champion',
          'name': 'Kindness Champion',
          'artUrl': 'https://cdn.example.com/kc.png',
        },
      ],
  'source': 'GAME',
  'matchId': matchId,
};

GameBadgeEarnedEvent _event({
  String matchId = _matchId,
  List<Map<String, dynamic>>? badges,
}) => GameBadgeEarnedEvent.fromJson(_payload(matchId: matchId, badges: badges));

const _finished = GameMatchFinishedEvent(matchId: _matchId);

void main() {
  group('GameBadgeEarnedEvent.fromJson', () {
    test('reads the REALTIME.md payload', () {
      final event = GameBadgeEarnedEvent.fromJson({
        'badges': [
          {
            'id': 'b1',
            'code': 'kindness_champion',
            'name': 'Kindness Champion',
            'artUrl': 'https://cdn.example.com/kc.png',
          },
          {'id': 'b2', 'code': 'speak_up', 'name': 'Speak Up', 'artUrl': null},
          {'code': 'no_id', 'name': 'Broken'},
          'not-a-map',
        ],
        'source': 'GAME',
        'matchId': _matchId,
      });

      expect(event.matchId, _matchId);
      expect(event.source, 'GAME');
      expect(event.badges.map((b) => b.id), ['b1', 'b2']);
      final first = event.badges.first;
      expect(first.name, 'Kindness Champion');
      expect(first.assetPath, 'https://cdn.example.com/kc.png');
      expect(first.isEarned, isTrue);
      expect(first.earnedDescription, GameBadgeEarnedEvent.defaultDescription);
      // No artUrl: falls back to the bundled art for a known code.
      expect(event.badges[1].assetPath, 'assets/badges/badge_speak_up.png');
    });
  });

  group('GameSocketService.handleBadgeEarned', () {
    test('emits parsed events and drops empty or malformed ones', () async {
      final service = GameSocketService();
      final received = <GameBadgeEarnedEvent>[];
      final sub = service.onBadgeEarned.listen(received.add);

      service.handleBadgeEarned('garbage');
      service.handleBadgeEarned(_payload(badges: const []));
      service.handleBadgeEarned(_payload());
      await Future<void>.delayed(Duration.zero);

      expect(received, hasLength(1));
      expect(received.single.badges.single.code, 'kindness_champion');
      await sub.cancel();
    });
  });

  group('GamePlayController badges (D72)', () {
    late List<String> shown;

    GamePlayController putController({BadgePresenter? presenter}) {
      return Get.put(
        GamePlayController(
          initialSnapshot: const GameMatchSnapshot(
            matchId: _matchId,
            mode: 'SINGLE',
            phase: 'PLAYING',
          ),
          currentUserId: 'u1',
          socketService: GameSocketService(),
          badgePresenter:
              presenter ??
              (BadgeModel badge) async {
                shown.add(badge.id);
              },
          badgeRevealDelay: const Duration(seconds: 2),
        ),
      );
    }

    setUp(() {
      shown = [];
      Get.testMode = true;
    });

    tearDown(Get.reset);

    testWidgets('waits for the results, then shows each badge once in order', (
      tester,
    ) async {
      final controller = putController();

      controller.onBadgeEarned(
        _event(
          badges: [
            {'id': 'b1', 'code': 'kindness_champion', 'name': 'KC'},
            {'id': 'b2', 'code': 'speak_up', 'name': 'SU'},
          ],
        ),
      );
      await tester.pump(const Duration(seconds: 5));
      expect(shown, isEmpty, reason: 'no results on screen yet');

      controller.matchFinished.value = _finished;
      await tester.pump(const Duration(seconds: 1));
      expect(shown, isEmpty, reason: 'results stay visible first');

      await tester.pump(const Duration(seconds: 1));
      expect(shown, ['b1', 'b2']);
      expect(controller.pendingBadges, isEmpty);

      // Duplicate id and a badge for another match are ignored.
      controller.onBadgeEarned(
        _event(
          badges: [
            {'id': 'b1', 'code': 'kindness_champion', 'name': 'KC'},
          ],
        ),
      );
      controller.onBadgeEarned(_event(matchId: 'other-match'));
      await tester.pump();
      expect(shown, ['b1', 'b2']);

      // A new badge after the reveal shows straight away.
      controller.onBadgeEarned(
        _event(
          badges: [
            {'id': 'b3', 'code': 'helping_hand', 'name': 'HH'},
          ],
        ),
      );
      await tester.pump();
      expect(shown, ['b1', 'b2', 'b3']);

      await Get.delete<GamePlayController>();
    });

    testWidgets('Back to Lobby shows waiting badges before leaving', (
      tester,
    ) async {
      await tester.pumpWidget(
        GetMaterialApp(
          initialRoute: '/game',
          getPages: [
            GetPage(name: '/game', page: () => const SizedBox()),
            GetPage(name: Routes.GAME_MODE_SELECT, page: () => const SizedBox()),
          ],
        ),
      );

      final closeCard = Completer<void>();
      final controller = putController(
        presenter: (badge) {
          shown.add(badge.id);
          return closeCard.future;
        },
      );
      controller.matchFinished.value = _finished;
      controller.onBadgeEarned(_event());

      final leaving = controller.onBackToLobby();
      await tester.pump();
      expect(shown, ['b1'], reason: 'card shows without waiting for the delay');
      expect(Get.currentRoute, '/game', reason: 'still here while card open');

      closeCard.complete();
      await leaving;
      await tester.pumpAndSettle();
      expect(Get.currentRoute, Routes.GAME_MODE_SELECT);

      // The cancelled reveal timer must not show the badge a second time.
      await tester.pump(const Duration(seconds: 3));
      expect(shown, ['b1']);

      await Get.delete<GamePlayController>();
    });
  });
}
