import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';

import '../../models/game_player_intro.dart';

/// Full-screen player intro card (D73): "Number {n}" and the nickname, one
/// player at a time, before the 3-2-1 countdown. Same look as
/// [GameCountdownOverlay]. A player without a number shows the nickname only.
class GamePlayerIntroOverlay extends StatelessWidget {
  const GamePlayerIntroOverlay({
    super.key,
    required this.intro,
    required this.index,
  });

  final GamePlayerIntroEvent intro;
  final int index;

  static const _shadow = [
    Shadow(offset: Offset(0, 3), blurRadius: 8, color: Color(0x88000000)),
  ];

  @override
  Widget build(BuildContext context) {
    if (intro.order.isEmpty) return const SizedBox.shrink();
    final current = index.clamp(0, intro.order.length - 1);
    final player = intro.order[current];
    final number = player.jerseyNumber;
    final nickname = (player.nickname?.trim().isNotEmpty ?? false)
        ? player.nickname!.trim()
        : 'Player';

    return Positioned.fill(
      child: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
          child: Container(
            color: const Color(0x992E0854),
            padding: EdgeInsets.symmetric(horizontal: 24.w),
            child: Center(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 300),
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: ScaleTransition(
                    scale: Tween(begin: 0.85, end: 1.0).animate(animation),
                    child: child,
                  ),
                ),
                child: Column(
                  key: ValueKey('intro-card-$current'),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (number != null)
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'Number $number',
                          style: TextStyle(
                            fontSize: 64.sp,
                            fontWeight: FontWeight.w900,
                            height: 1.0,
                            color: const Color(0xFFFFB74D),
                            shadows: const [
                              Shadow(
                                offset: Offset(0, 6),
                                blurRadius: 4,
                                color: Color(0x66000000),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (number != null) SizedBox(height: 16.h),
                    Text(
                      nickname,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: number != null ? 36.sp : 48.sp,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        letterSpacing: 0.5,
                        shadows: _shadow,
                      ),
                    ),
                    SizedBox(height: 28.h),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < intro.order.length; i++)
                          Container(
                            width: (i == current ? 18 : 8).w,
                            height: 8.w,
                            margin: EdgeInsets.symmetric(horizontal: 3.w),
                            decoration: BoxDecoration(
                              color: i == current
                                  ? const Color(0xFFFFB74D)
                                  : Colors.white38,
                              borderRadius: BorderRadius.circular(4.r),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
