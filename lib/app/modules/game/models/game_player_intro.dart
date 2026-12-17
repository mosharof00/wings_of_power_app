/// One player card in the `match:intro` sequence (REALTIME.md, D73).
class GameIntroPlayer {
  const GameIntroPlayer({required this.userId, this.nickname, this.jerseyNumber});

  final String userId;
  final String? nickname;

  /// The server's number. Null means: show the nickname only, play no sound.
  final int? jerseyNumber;

  factory GameIntroPlayer.fromJson(Map<String, dynamic> json) {
    final number = json['jerseyNumber'] ?? json['jersey_number'];
    return GameIntroPlayer(
      userId: (json['userId'] ?? json['user_id'] ?? '').toString(),
      nickname: json['nickname']?.toString(),
      jerseyNumber: number is num ? number.toInt() : null,
    );
  }
}

/// `match:intro` (S→C), also sent as the snapshot's `playerIntro` while the
/// intro is running. Cards show one at a time for [cardMs] each, ending at
/// [deadlineAt]; then the server sends `match:countdown`.
class GamePlayerIntroEvent {
  const GamePlayerIntroEvent({
    required this.matchId,
    required this.order,
    required this.cardMs,
    required this.deadlineAt,
    this.serverNow,
  });

  static const defaultCardMs = 2000;

  final String matchId;
  final List<GameIntroPlayer> order;
  final int cardMs;
  final DateTime deadlineAt;
  final DateTime? serverNow;

  /// Server time the first card started.
  DateTime get startsAt =>
      deadlineAt.subtract(Duration(milliseconds: cardMs * order.length));

  /// Which card shows at [serverTime] (clamped to the first and last card).
  int cardIndexAt(DateTime serverTime) {
    if (order.isEmpty) return 0;
    final elapsed = serverTime.difference(startsAt).inMilliseconds;
    final index = cardMs <= 0 ? 0 : elapsed ~/ cardMs;
    return index.clamp(0, order.length - 1);
  }

  static GamePlayerIntroEvent? tryParse(Object? data) {
    if (data is! Map) return null;
    final json = Map<String, dynamic>.from(data);
    final deadline = DateTime.tryParse((json['deadlineAt'] ?? '').toString());
    final rawOrder = json['order'];
    if (deadline == null || rawOrder is! List) return null;
    final order = <GameIntroPlayer>[
      for (final entry in rawOrder)
        if (entry is Map) GameIntroPlayer.fromJson(Map<String, dynamic>.from(entry)),
    ];
    final cardMs = json['cardMs'];
    return GamePlayerIntroEvent(
      matchId: (json['matchId'] ?? json['match_id'] ?? '').toString(),
      order: order,
      cardMs: cardMs is num && cardMs > 0 ? cardMs.toInt() : defaultCardMs,
      deadlineAt: deadline,
      serverNow: DateTime.tryParse((json['serverNow'] ?? '').toString()),
    );
  }
}
