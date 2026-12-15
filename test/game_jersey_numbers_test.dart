import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:wings_of_power_app/app/data/models/game_match.dart';
import 'package:wings_of_power_app/app/modules/game/views/game_match_hold_view.dart';

/// `match:found` for a queued 1v1, as the backend sends it (REALTIME.md,
/// T-BE-042).
Map<String, dynamic> _matchFound({bool withNumbers = true}) => {
  'matchId': 'm-1v1',
  'mode': 'ONE_V_ONE',
  'phase': 'QUEUED',
  'teams': [
    {
      'id': 'team-a',
      'label': 'Team A',
      'members': [
        {
          'userId': 'u-alex',
          'nickname': 'Alex',
          'avatarUrl': null,
          'heroId': null,
          if (withNumbers) 'jerseyNumber': 1,
        },
      ],
    },
    {
      'id': 'team-b',
      'label': 'Team B',
      'members': [
        {
          'userId': 'u-casey',
          'nickname': 'Casey',
          'avatarUrl': null,
          'heroId': null,
          if (withNumbers) 'jerseyNumber': 2,
        },
      ],
    },
  ],
};

FlutterExceptionHandler? _originalOnError;

Future<void> _pumpHold(WidgetTester tester, GameMatchSnapshot snapshot) async {
  // The test font draws every glyph a full em wide, so the fixed
  // "BASKETBALL GAME SHOW" top-bar label overflows in tests only. These tests
  // check jersey text, so only RenderFlex overflow is ignored here.
  _originalOnError = FlutterError.onError;
  FlutterError.onError = (details) {
    if (details.exceptionAsString().contains('A RenderFlex overflowed')) return;
    _originalOnError?.call(details);
  };
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ScreenUtilInit(
      designSize: const Size(375, 812),
      minTextAdapt: true, // same as main.dart
      splitScreenMode: true,
      builder: (_, _) => GetMaterialApp(
        home: GameMatchHoldView(
          snapshot: snapshot,
          currentUserId: 'u-alex',
          currentUserNickname: 'Alex',
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _disposeHold(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump();
  FlutterError.onError = _originalOnError;
}

void main() {
  setUp(() => Get.testMode = true);
  tearDown(Get.reset);

  group('jersey numbers come only from the server (T-GAME-015)', () {
    test('match:found members carry the server numbers', () {
      final snap = GameMatchSnapshot.fromJson(_matchFound());
      expect(snap.allParticipants.map((p) => p.jerseyNumber), [1, 2]);
    });

    test('a member without a number stays without one', () {
      final snap = GameMatchSnapshot.fromJson(_matchFound(withNumbers: false));
      expect(snap.allParticipants.map((p) => p.jerseyNumber), [null, null]);
    });

    test('the placeholder opponent has no made-up number', () {
      const empty = GameMatchSnapshot(
        matchId: 'm-empty',
        mode: 'SINGLE',
        phase: 'QUEUED',
      );
      final placeholder = empty.botOrOpponent('u-alex');
      expect(placeholder.isBot, isTrue);
      expect(placeholder.jerseyNumber, isNull);
    });

    testWidgets('hold screen shows the server numbers', (tester) async {
      await _pumpHold(tester, GameMatchSnapshot.fromJson(_matchFound()));

      expect(find.text('Jersey #1'), findsOneWidget);
      expect(find.text('Jersey #2'), findsOneWidget);

      await _disposeHold(tester);
    });

    testWidgets('hold screen shows nickname only when no number was sent', (
      tester,
    ) async {
      await _pumpHold(
        tester,
        GameMatchSnapshot.fromJson(_matchFound(withNumbers: false)),
      );

      expect(find.textContaining('Jersey #'), findsNothing);
      expect(find.text('Alex'), findsWidgets);
      expect(find.text('Casey'), findsWidgets);

      await _disposeHold(tester);
    });
  });
}
