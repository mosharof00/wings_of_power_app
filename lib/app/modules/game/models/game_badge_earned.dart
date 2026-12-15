import 'package:wings_of_power_app/app/data/models/achievement_models.dart';

/// `badge:earned` (S→C, room `user:{id}`), sent after `match:finished` when
/// the match-end badge check earns one or more badges (D70, REALTIME.md).
class GameBadgeEarnedEvent {
  const GameBadgeEarnedEvent({
    required this.badges,
    this.matchId,
    this.source = 'GAME',
  });

  static const defaultDescription = 'You earned this badge in the Game Show!';

  final List<BadgeModel> badges;
  final String? matchId;
  final String source;

  factory GameBadgeEarnedEvent.fromJson(Map<String, dynamic> json) {
    final raw = json['badges'];
    final badges = <BadgeModel>[];
    if (raw is List) {
      for (final entry in raw) {
        if (entry is! Map) continue;
        final badge = BadgeModel.fromJson(Map<String, dynamic>.from(entry));
        if (badge.id.isEmpty) continue;
        badges.add(
          badge.copyWith(
            isEarned: true,
            earnedDescription: badge.earnedDescription ?? defaultDescription,
          ),
        );
      }
    }
    final matchId = (json['matchId'] ?? json['match_id'])?.toString();
    return GameBadgeEarnedEvent(
      badges: badges,
      matchId: matchId == null || matchId.isEmpty ? null : matchId,
      source: (json['source'] ?? 'GAME').toString(),
    );
  }
}
