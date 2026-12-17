import 'dart:async';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:wings_of_power_app/app/core/config/app_config.dart';
import 'package:wings_of_power_app/app/data/models/achievement_models.dart';
import 'package:wings_of_power_app/app/data/models/game_match.dart';
import 'package:wings_of_power_app/app/data/repositories/igame_repository.dart';
import 'package:wings_of_power_app/app/data/services/game_socket_service.dart';
import 'package:wings_of_power_app/app/modules/achievements/views/widgets/badge_unlock_dialog.dart';
import 'package:wings_of_power_app/app/routes/app_pages.dart';
import '../controllers/game_mode_select_controller.dart';
import '../models/game_badge_earned.dart';
import '../models/game_match_finished.dart';
import '../models/game_player_intro.dart';
import '../services/intro_announcer.dart';
import '../models/game_help_events.dart';
import '../views/widgets/game_leave_confirm_modal.dart';
import '../views/widgets/game_power_wings_sheet.dart';

enum GamePhase {
  hold,
  intro, // player intro cards before the countdown (D73)
  countdown,
  roundIntro,
  question,
  shootout,
  roundComplete,
  complete,
}

enum QuestionSubPhase {
  buzzerActive,
  buzzedYou,
  buzzedOther,
  answerResult,
  stealActive,
  votingActive,
  voteWaitingTeammates,
  voteWaitingOtherTeam,
  voteResult,
}

/// Shows one earned badge and completes when the student closes it.
typedef BadgePresenter = Future<void> Function(BadgeModel badge);

class GamePlayController extends GetxController {
  GamePlayController({
    required GameMatchSnapshot initialSnapshot,
    this.currentUserId,
    this.currentUserNickname,
    IGameRepository? repository,
    GameSocketService? socketService,
    BadgePresenter? badgePresenter,
    this.badgeRevealDelay = const Duration(milliseconds: 2500),
    IntroAnnouncer? introAnnouncer,
  })  : snapshot = initialSnapshot.obs,
        _badgePresenter = badgePresenter ?? _showBadgeCard,
        _announcer = introAnnouncer ?? AssetIntroAnnouncer(),
        _repository = repository ??
            (Get.isRegistered<IGameRepository>()
                ? Get.find<IGameRepository>()
                : null),
        _socketService = socketService ??
            (Get.isRegistered<GameSocketService>()
                ? Get.find<GameSocketService>()
                : GameSocketService());

  final IGameRepository? _repository;
  final GameSocketService _socketService;
  final BadgePresenter _badgePresenter;
  final IntroAnnouncer _announcer;

  /// How long the final results stay visible before badge cards show (D72).
  final Duration badgeRevealDelay;
  final String? currentUserId;
  final String? currentUserNickname;

  final Rx<GameMatchSnapshot> snapshot;
  final phase = GamePhase.hold.obs;
  final questionSubPhase = QuestionSubPhase.buzzerActive.obs;

  // Countdown
  final countdownValue = 3.obs;

  // Player intro (match:intro, D73)
  final playerIntro = Rxn<GamePlayerIntroEvent>();
  final introCardIndex = 0.obs;
  Timer? _introTicker;
  int _announcedIntroIndex = -1;

  // Question & Round Intro
  final currentIntro = Rxn<GameRoundIntroEvent>();
  final currentQuestion = Rxn<GameQuestionEvent>();
  final buzzWinner = Rxn<GameBuzzWinnerEvent>();
  final waiting = Rxn<GameWaitingEvent>();
  final answerResult = Rxn<GameAnswerResultEvent>();
  final stealOpen = Rxn<GameStealOpenEvent>();

  // Clock Timer
  DateTime? _activeDeadline;
  final secondsLeft = 0.obs;
  final timerString = '00:10'.obs;
  Timer? _clockTicker;

  // Selection & Scores
  final selectedOptionIndex = RxnInt();
  final isBuzzing = false.obs;
  final isSubmittingAnswer = false.obs;
  final hasPassed = false.obs;
  final serverCanPass = RxnBool();
  final buzzWinnerLine = RxnString();
  final suggestedOptionIndex = RxnInt();
  final suggestedByName = RxnString();
  final activeHelpRequest = Rxn<GameHelpRequestEvent>();
  final teamScores = <String, int>{}.obs;

  // Q2 Defense Round
  final freeTextAnswer = ''.obs;
  late final TextEditingController freeTextController;
  final isFreeTextSubmitted = false.obs;
  final isWaitingOthers = false.obs;
  final showKindnessCelebration = false.obs;
  final kindnessAwarded = 0.obs;

  // Q3 Hobby Hoops & Powers
  final hasUsedPower = false.obs;
  final activePowerEffect = Rxn<GamePowerEffectEvent>();
  final removedOptionIndices = <int>[].obs;
  final currentHint = RxnString();
  final prismWeights = <num>[].obs;
  final showingPowerBanner = Rxn<GamePowerEffectEvent>();
  Timer? _bannerTimer;

  // Shootout & Round Complete
  final shootoutStart = Rxn<GameShootoutStartEvent>();
  final shootoutResult = Rxn<GameShootoutResultEvent>();
  final roundComplete = Rxn<GameRoundCompleteEvent>();
  final hasSwiped = false.obs;
  final isSubmittingAck = false.obs;

  // Q4 Wings Final & Voting
  final voteOpen = Rxn<GameVoteOpenEvent>();
  final voteUpdate = Rxn<GameVoteUpdateEvent>();
  final voteResult = Rxn<GameVoteResultEvent>();
  final selectedVoteOptionIndex = RxnInt();
  final isVoteSubmitted = false.obs;
  final showVoteResultSheet = false.obs;
  final isVoteResultRevealed = false.obs;
  final votingTeamLabel = RxnString();

  // Match Finished & Championship Results
  final matchFinished = Rxn<GameMatchFinishedEvent>();

  // Badges earned in this match (badge:earned, D72)
  final pendingBadges = <BadgeModel>[].obs;
  final _seenBadgeIds = <String>{};
  Worker? _matchFinishedWorker;
  Timer? _badgeRevealTimer;
  bool _badgeRevealReady = false;
  Future<void>? _badgeDrain;
  bool _leavingToLobby = false;

  // Peer Left Banner & Reconnect Grace
  final peerLeftBanner = Rxn<GamePeerLeftEvent>();
  Timer? _peerLeftTimer;
  Timer? _mockGraceTimer;

  // Subscriptions
  final List<StreamSubscription> _subscriptions = [];
  Duration _serverClockOffset = Duration.zero;

  bool get isReconnecting =>
      !AppConfig.useMocks && !_socketService.isConnected.value;

  String get youParticipantId {
    if (currentUserId != null && currentUserId!.isNotEmpty) {
      final mem = snapshot.value.allParticipants
          .firstWhereOrNull((p) => p.userId == currentUserId && !p.isBot);
      if (mem?.id != null && mem!.id!.isNotEmpty) {
        return mem.id!;
      }
    }
    final youFromSnap = snapshot.value.you?.participantId;
    if (youFromSnap != null && youFromSnap.isNotEmpty) return youFromSnap;
    final mem = snapshot.value.allParticipants
        .firstWhereOrNull((p) => p.userId == currentUserId && !p.isBot);
    return mem?.id ?? 'part-you-1';
  }

  bool get canPass {
    if (hasPassed.value) return false;
    if (questionSubPhase.value != QuestionSubPhase.buzzedYou) return false;

    final rType = currentQuestion.value?.roundType ??
        currentIntro.value?.roundType ??
        snapshot.value.roundType;
    if (rType == 'Q2_DEFENSE' || rType == 'Q4_FINALS' || rType == 'ROUND_4') {
      return false;
    }

    final mode = snapshot.value.mode;
    if (mode == 'SINGLE' || mode == 'ONE_V_ONE') return false;

    final teams = snapshot.value.teams;
    final youTeam = teams.firstWhereOrNull((t) =>
        t.members.any((m) => m.userId == currentUserId || m.id == youParticipantId));
    final connectedTeammates = youTeam?.members.where((m) => !m.isBot).toList() ?? [];
    if (connectedTeammates.length <= 1) return false;

    if (serverCanPass.value != null) {
      return serverCanPass.value! && !hasPassed.value;
    }
    final you = snapshot.value.you;
    if (you != null && you.canPass) return true;
    return true;
  }

  bool get isShooter =>
      shootoutStart.value?.shooterParticipantId == youParticipantId;

  String get shooterName {
    final shot = shootoutStart.value;
    if (shot == null) return 'Shooter';
    final player = snapshot.value.allParticipants.firstWhereOrNull(
      (player) => player.id == shot.shooterParticipantId,
    );
    return player?.nickname ?? shot.shooterName;
  }

  String get shooterTeamLabel {
    final start = shootoutStart.value;
    if (start == null) return 'Team A';
    final pId = start.shooterParticipantId;
    for (final t in snapshot.value.teams) {
      if (t.members.any((m) => m.id == pId)) {
        return t.label;
      }
    }
    return 'Team A';
  }

  int get shooterTeamXp {
    final start = shootoutStart.value;
    if (start == null) return 0;
    for (final t in snapshot.value.teams) {
      if (t.members.any((m) => m.id == start.shooterParticipantId)) {
        return teamScores['${t.id}_xp'] ?? t.scoreXp;
      }
    }
    return 0;
  }

  bool get isQ2Defense {
    final rType = currentQuestion.value?.roundType ??
        currentIntro.value?.roundType ??
        snapshot.value.roundType;
    return rType == 'Q2_DEFENSE' || rType == 'ROUND_2';
  }

  bool get isQ3Hobby {
    final rType = currentQuestion.value?.roundType ??
        currentIntro.value?.roundType ??
        snapshot.value.roundType;
    return rType == 'Q3_HOBBY' || rType == 'ROUND_3';
  }

  bool get isQ4Finals {
    final rType = currentQuestion.value?.roundType ??
        currentIntro.value?.roundType ??
        snapshot.value.roundType;
    return rType == 'Q4_FINALS' || rType == 'ROUND_4' || rType == 'Q4';
  }

  bool get isVotingActive =>
      questionSubPhase.value == QuestionSubPhase.votingActive;

  bool get canSubmitVote =>
      isVotingActive &&
      !isVoteSubmitted.value &&
      selectedVoteOptionIndex.value != null;

  void onVoteOptionTap(int index) {
    if (questionSubPhase.value != QuestionSubPhase.votingActive) return;
    if (isVoteSubmitted.value) return;
    selectedVoteOptionIndex.value = index;
    selectedOptionIndex.value = index;
  }

  void onVoteNowTap() {
    if (!canSubmitVote || !_canSendAction) return;
    final q = currentQuestion.value;
    if (q == null) return;
    final idx = selectedVoteOptionIndex.value;
    if (idx == null) return;

    isVoteSubmitted.value = true;
    _socketService.vote(
      matchId: snapshot.value.matchId,
      roundId: q.roundId,
      questionId: q.questionId,
      selectedIndex: idx,
    );

    // On a 1-person team, resolves immediately once vote is submitted without waiting for ghost teammates.
    final youTeam = snapshot.value.teams.firstWhereOrNull((t) =>
        t.members.any((m) => m.userId == currentUserId || m.id == youParticipantId));
    final connectedMembers = youTeam?.members.where((m) => !m.isBot).toList() ?? [];
    if (connectedMembers.length > 1 && voteResult.value == null) {
      questionSubPhase.value = QuestionSubPhase.voteWaitingTeammates;
    }
  }

  void onSeeTheResultTap() {
    isVoteResultRevealed.value = true;
    final vr = voteResult.value;
    if (vr != null && vr.correct) {
      // Correct vote earns the ball and triggers shootout
      Timer(const Duration(milliseconds: 1600), () {
        showVoteResultSheet.value = false;
        final q = currentQuestion.value;
        _socketService.startMockShootout(
          roundId: q?.roundId ?? 'mock-shootout-q4',
          shooterParticipantId: youParticipantId,
          shooterName: currentUserNickname ?? 'Alex',
          roundType: 'Q4_FINALS',
        );
      });
    } else {
      Timer(const Duration(milliseconds: 2000), () {
        showVoteResultSheet.value = false;
      });
    }
  }

  List<HeroPowerInfo> get usablePowerChips {
    if (!isQ3Hobby) return const [];
    final you = snapshot.value.you;
    if (you != null && you.usablePowers.isNotEmpty) {
      final list = <HeroPowerInfo>[];
      for (final code in you.usablePowers) {
        final info = HeroPowerInfo.findByPowerCode(code);
        if (info != null) list.add(info);
      }
      if (list.isNotEmpty) return list;
    }

    final yourCode = you?.powerCode;
    if (yourCode != null && yourCode.isNotEmpty) {
      final info = HeroPowerInfo.findByPowerCode(yourCode);
      if (info != null) return [info];
    }

    final mem = snapshot.value.allParticipants
        .firstWhereOrNull((p) => p.userId == currentUserId || p.id == youParticipantId);
    if (mem?.powerCode != null && mem!.powerCode!.isNotEmpty) {
      final info = HeroPowerInfo.findByPowerCode(mem.powerCode);
      if (info != null) return [info];
    }

    final heroId = you?.heroId ?? mem?.heroId;
    if (heroId != null && heroId.isNotEmpty) {
      final info = HeroPowerInfo.findByHeroIdOrCode(heroId);
      if (info != null) return [info];
    }

    final defaultInfo = HeroPowerInfo.findByPowerCode('LAB');
    return defaultInfo != null ? [defaultInfo] : const [];
  }

  bool get canUsePower {
    if (!isQ3Hobby) return false;
    if (hasUsedPower.value) return false;
    if (questionSubPhase.value != QuestionSubPhase.buzzedYou) return false;
    if (isSubmittingAnswer.value) return false;
    if (selectedOptionIndex.value != null) return false;
    return true;
  }

  void onUsePower(String powerCode) {
    if (!canUsePower || !_canSendAction) return;
    final q = currentQuestion.value;
    if (q == null) return;

    if (powerCode.toUpperCase() == 'HARMONY') {
      final teams = snapshot.value.teams;
      final isSingleOr1v1 = snapshot.value.mode == 'SINGLE' ||
          snapshot.value.mode == 'ONE_V_ONE' ||
          teams.every((t) => t.members.where((m) => !m.isBot).length <= 1);
      if (isSingleOr1v1) {
        // Harmony in 1v1 on NO_TEAMMATE shows no ask-for-help flow
        return;
      }

      hasUsedPower.value = true;
      final effectEvent = GamePowerEffectEvent.fromJson({
        'roundId': q.roundId,
        'userId': currentUserId ?? 'mock-student-id',
        'participantId': youParticipantId,
        'powerCode': 'HARMONY',
        'effect': {
          'type': 'harmony',
          'title': 'Congratulations!',
          'subtitle': 'Your teammate is here to help!',
        },
      });
      showingPowerBanner.value = effectEvent;
      _socketService.usePower(q.roundId, powerCode);
      return;
    }

    _socketService.usePower(q.roundId, powerCode);
  }

  void onAskForHelpTap() {
    final q = currentQuestion.value;
    if (q == null) return;
    showingPowerBanner.value = null;
    _socketService.requestHelp(q.roundId);
  }

  void onSendHelpSuggest(int optionIndex) {
    final req = activeHelpRequest.value;
    if (req == null) return;
    activeHelpRequest.value = null;
    _socketService.suggestHelp(
      roundId: req.roundId,
      forUserId: req.fromUserId,
      optionIndex: optionIndex,
    );
  }

  bool get canSubmitFreeText {
    return !isFreeTextSubmitted.value &&
        !isSubmittingAnswer.value &&
        freeTextAnswer.value.trim().isNotEmpty;
  }

  int getTeamCoins(int teamIndex) => getTeamKindness(teamIndex);

  int getTeamKindness(int teamIndex) {
    final teams = snapshot.value.teams;
    if (teamIndex >= teams.length) return 0;
    final team = teams[teamIndex];
    return teamScores['${team.id}_kindness'] ?? team.scoreKindness;
  }

  String get currentRoundSubtitle {
    if (isQ2Defense) return 'Round 2';
    final rType = currentQuestion.value?.roundType ??
        currentIntro.value?.roundType ??
        snapshot.value.roundType;
    if (rType == 'Q3_HOBBY') return 'Round 3';
    if (rType == 'Q4_FINALS') return 'Round 4';
    return 'Round 1';
  }

  String get currentRoundTitle {
    if (isQ2Defense) return 'Defense Round';
    final rType = currentQuestion.value?.roundType ??
        currentIntro.value?.roundType ??
        snapshot.value.roundType;
    if (rType == 'Q3_HOBBY') return 'Hobby Hoops';
    if (rType == 'Q4_FINALS') return 'Wings Final';
    return 'Warm-Up Hoops';
  }

  @override
  void onInit() {
    super.onInit();
    freeTextController = TextEditingController();
    _initScoresFromSnapshot();
    final you = snapshot.value.you;
    if (you != null && you.powerUsed) {
      hasUsedPower.value = true;
    } else {
      final mem = snapshot.value.allParticipants
          .firstWhereOrNull((p) => p.userId == currentUserId || p.id == youParticipantId);
      if (mem != null && mem.powerUsed) {
        hasUsedPower.value = true;
      }
    }
    final serverNow = snapshot.value.serverNow;
    if (serverNow != null) {
      _serverClockOffset = serverNow.difference(DateTime.now());
    }
    _listenSocketEvents();
    _matchFinishedWorker = ever<GameMatchFinishedEvent?>(matchFinished, (event) {
      if (event != null) _onResultsShown();
    });
    _startClockTicker();
    if (!AppConfig.useMocks && _socketService.isConnected.value) {
      _socketService.requestSnapshot(snapshot.value.matchId);
    }

    // Check if initial snapshot is already in countdown or playing
    final pendingIntro = _socketService.latestPlayerIntro.value;
    if (pendingIntro != null) startPlayerIntro(pendingIntro);

    final snapPhase = snapshot.value.phase.toUpperCase();
    if (snapPhase == 'COUNTDOWN' && phase.value != GamePhase.intro) {
      phase.value = GamePhase.countdown;
      _activeDeadline = snapshot.value.deadlineAt ??
          DateTime.now().add(const Duration(seconds: 3));
      _updateTimerDerived();
    } else if (snapPhase == 'PLAYING') {
      phase.value = GamePhase.question;
    }
  }

  void _initScoresFromSnapshot() {
    final scores = snapshot.value.scores;
    if (scores != null) _updateScores(scores);
  }

  DateTime get _serverTime => DateTime.now().add(_serverClockOffset);

  /// Shows the player intro cards for this match, timed by the server clock
  /// (D73). A repeat of the same intro (event + reconnect snapshot) keeps the
  /// current card; an intro that already ended, or one for another match, is
  /// ignored. It never interrupts a match that is already playing.
  @visibleForTesting
  void startPlayerIntro(GamePlayerIntroEvent event) {
    if (isClosed ||
        event.matchId != snapshot.value.matchId ||
        event.order.isEmpty) {
      return;
    }
    if (phase.value != GamePhase.hold &&
        phase.value != GamePhase.countdown &&
        phase.value != GamePhase.intro) {
      return;
    }
    final serverNow = event.serverNow;
    if (serverNow != null) {
      _serverClockOffset = serverNow.difference(DateTime.now());
    }
    if (!_serverTime.isBefore(event.deadlineAt)) return;

    if (playerIntro.value?.deadlineAt != event.deadlineAt) {
      _announcedIntroIndex = -1;
    }
    playerIntro.value = event;
    phase.value = GamePhase.intro;
    _introTicker?.cancel();
    _tickPlayerIntro();
    _introTicker = Timer.periodic(
      const Duration(milliseconds: 100),
      (_) => _tickPlayerIntro(),
    );
  }

  void _tickPlayerIntro() {
    final intro = playerIntro.value;
    if (intro == null || isClosed) return;
    final index = intro.cardIndexAt(_serverTime);
    introCardIndex.value = index;
    if (index != _announcedIntroIndex) {
      _announcedIntroIndex = index;
      _announcer.announce(intro.order[index].jerseyNumber);
    }
  }

  void _endPlayerIntro() {
    _introTicker?.cancel();
    _introTicker = null;
    playerIntro.value = null;
  }

  void showPeerLeftToast(GamePeerLeftEvent event) {
    peerLeftBanner.value = event;
    _peerLeftTimer?.cancel();
    _peerLeftTimer = Timer(const Duration(seconds: 6), () {
      peerLeftBanner.value = null;
    });
  }

  void _listenSocketEvents() {
    _subscriptions.add(_socketService.onBadgeEarned.listen(onBadgeEarned));
    _subscriptions.add(
      _socketService.onMatchFound.listen((s) {
        snapshot.value = s;
        _initScoresFromSnapshot();
      }),
    );

    _subscriptions.add(
      _socketService.onSnapshotData.listen((data) {
        final restored = GameMatchSnapshot.fromJson(data);
        if (restored.matchId == snapshot.value.matchId) {
          _handleSnapshotRestore(restored, data);
        }
      }),
    );

    _subscriptions.add(_socketService.onSnapshotData.listen((data) {
      _handleSnapshotRestore(snapshot.value, data);
    }));

    _subscriptions.add(_socketService.onPeerLeft.listen((event) {
      showPeerLeftToast(event);
    }));

    _subscriptions.add(_socketService.onPlayerIntro.listen(startPlayerIntro));

    _subscriptions.add(_socketService.onCountdown.listen((event) {
      _endPlayerIntro();
      phase.value = GamePhase.countdown;
      countdownValue.value = event.value;
      _activeDeadline = event.deadlineAt ??
          DateTime.now().add(Duration(seconds: event.value));
      _updateTimerDerived();
    }));

    _subscriptions.add(_socketService.onRoundIntro.listen((event) {
      currentIntro.value = event;
      phase.value = GamePhase.roundIntro;
      _activeDeadline = event.deadlineAt;
      _updateTimerDerived();
    }));

    _subscriptions.add(_socketService.onQuestion.listen((event) {
      currentQuestion.value = event;
      phase.value = GamePhase.question;
      questionSubPhase.value = QuestionSubPhase.buzzerActive;
      buzzWinner.value = null;
      waiting.value = null;
      answerResult.value = null;
      stealOpen.value = null;
      selectedOptionIndex.value = null;
      isBuzzing.value = false;
      isSubmittingAnswer.value = false;

      // Reset Q2 Defense state
      freeTextAnswer.value = '';
      freeTextController.clear();
      isFreeTextSubmitted.value = false;
      isWaitingOthers.value = false;
      showKindnessCelebration.value = false;

      // Reset Q3 Power Effects for this question
      removedOptionIndices.clear();
      currentHint.value = null;
      prismWeights.clear();
      showingPowerBanner.value = null;
      _bannerTimer?.cancel();

      // Reset Q4 Voting state
      selectedVoteOptionIndex.value = null;
      isVoteSubmitted.value = false;
      showVoteResultSheet.value = false;
      isVoteResultRevealed.value = false;
      voteResult.value = null;
      voteUpdate.value = null;
      voteOpen.value = null;
      votingTeamLabel.value = null;

      // Reset Pass & Harmony Help state
      suggestedOptionIndex.value = null;
      suggestedByName.value = null;
      activeHelpRequest.value = null;
      buzzWinnerLine.value = null;
      hasPassed.value = false;
      serverCanPass.value = null;

      final defaultSec = (event.roundType == 'Q2_DEFENSE') ? 60 : 10;
      _activeDeadline = event.deadlineAt ??
          DateTime.now().add(Duration(seconds: defaultSec));
      _updateTimerDerived();
    }));

    _subscriptions.add(_socketService.onBuzzWinner.listen((event) {
      buzzWinner.value = event;

      if (isQ4Finals) {
        final youTeam = snapshot.value.teams.firstWhereOrNull((t) =>
            t.members.any((m) => m.userId == currentUserId || m.id == youParticipantId));
        final buzzingTeam = snapshot.value.teams.firstWhereOrNull((t) =>
            t.members.any((m) => m.userId == event.userId || m.id == event.participantId));

        final isYou = (event.userId.isNotEmpty && event.userId == currentUserId) ||
            (event.participantId.isNotEmpty &&
                event.participantId == youParticipantId);

        final isYourTeam = (buzzingTeam != null && youTeam != null && buzzingTeam.id == youTeam.id) || isYou;
        votingTeamLabel.value = buzzingTeam?.label ?? (isYourTeam ? (youTeam?.label ?? 'Team A') : 'Team B');

        _activeDeadline = event.deadlineAt ?? DateTime.now().add(const Duration(seconds: 20));
        _updateTimerDerived();

        if (isYourTeam) {
          questionSubPhase.value = QuestionSubPhase.votingActive;
        } else {
          questionSubPhase.value = QuestionSubPhase.voteWaitingOtherTeam;
        }
        return;
      }

      _activeDeadline = event.deadlineAt ??
          DateTime.now().add(const Duration(seconds: 10));
      _updateTimerDerived();

      final isYou = (event.userId.isNotEmpty && event.userId == currentUserId) ||
          (event.participantId.isNotEmpty &&
              event.participantId == youParticipantId);

      if (_socketService.latestCanPass.value != null) {
        serverCanPass.value = _socketService.latestCanPass.value;
      }
      if (_socketService.latestBuzzWinnerLine.value != null) {
        buzzWinnerLine.value = _socketService.latestBuzzWinnerLine.value;
      } else if (isYou && (hasPassed.value || serverCanPass.value == false) && snapshot.value.mode == 'FIVE_V_FIVE') {
        buzzWinnerLine.value = 'Your teammate passed to you';
      }

      if (isYou) {
        questionSubPhase.value = QuestionSubPhase.buzzedYou;
        isSubmittingAnswer.value = false;
      } else {
        questionSubPhase.value = QuestionSubPhase.buzzedOther;
      }
    }));

    _subscriptions.add(_socketService.onHelpRequest.listen((event) {
      final youTeam = snapshot.value.teams.firstWhereOrNull((t) =>
          t.members.any((m) => m.userId == currentUserId || m.id == youParticipantId));
      final requesterTeam = snapshot.value.teams.firstWhereOrNull((t) =>
          t.members.any((m) => m.userId == event.fromUserId));
      final isSameTeam = youTeam != null && requesterTeam != null && youTeam.id == requesterTeam.id;
      final isSelf = event.fromUserId != null &&
          (event.fromUserId == currentUserId || event.fromUserId == youParticipantId);

      if ((isSameTeam || youTeam == null) && !isSelf) {
        activeHelpRequest.value = event;
      }
    }));

    _subscriptions.add(_socketService.onHelpSuggest.listen((event) {
      if (questionSubPhase.value == QuestionSubPhase.buzzedYou) {
        suggestedOptionIndex.value = event.optionIndex;
        suggestedByName.value = event.fromNickname ?? 'Teammate';
      }
    }));

    _subscriptions.add(_socketService.onWaiting.listen((event) {
      waiting.value = event;
      if (isQ2Defense) {
        isWaitingOthers.value = true;
      } else if (isQ4Finals) {
        if (questionSubPhase.value != QuestionSubPhase.votingActive &&
            questionSubPhase.value != QuestionSubPhase.voteWaitingTeammates) {
          questionSubPhase.value = QuestionSubPhase.voteWaitingOtherTeam;
        }
      } else {
        if (questionSubPhase.value != QuestionSubPhase.buzzedYou) {
          questionSubPhase.value = QuestionSubPhase.buzzedOther;
        }
      }
    }));

    _subscriptions.add(_socketService.onVoteOpen.listen((event) {
      voteOpen.value = event;
      _activeDeadline = event.deadlineAt ?? DateTime.now().add(const Duration(seconds: 20));
      _updateTimerDerived();

      final youTeam = snapshot.value.teams.firstWhereOrNull((t) =>
          t.members.any((m) => m.userId == currentUserId || m.id == youParticipantId));
      final isYourTeam = (event.teamId != null && youTeam?.id == event.teamId) ||
          (event.teamLabel != null && youTeam?.label.toLowerCase() == event.teamLabel!.toLowerCase());

      votingTeamLabel.value = event.teamLabel ?? youTeam?.label ?? 'Team A';

      if (isYourTeam) {
        questionSubPhase.value = QuestionSubPhase.votingActive;
      } else {
        questionSubPhase.value = QuestionSubPhase.voteWaitingOtherTeam;
      }
    }));

    _subscriptions.add(_socketService.onVoteUpdate.listen((event) {
      voteUpdate.value = event;
    }));

    _subscriptions.add(_socketService.onVoteResult.listen((event) {
      voteResult.value = event;
      showVoteResultSheet.value = true;
      isVoteResultRevealed.value = false;
      questionSubPhase.value = QuestionSubPhase.voteResult;
    }));

    _subscriptions.add(_socketService.onAnswerResult.listen((event) {
      answerResult.value = event;
      questionSubPhase.value = QuestionSubPhase.answerResult;
      _updateScores(event.scores);
      if (isQ2Defense &&
          (event.kindnessDelta > 0 || event.scores.isNotEmpty)) {
        _handleKindnessResult(GameKindnessResultEvent(
          roundId: event.roundId,
          userId: event.userId,
          participantId: event.participantId,
          kindnessDelta: event.kindnessDelta,
          scores: event.scores,
        ));
      }
    }));

    _subscriptions.add(
      _socketService.onStealOpen.listen((event) {
        stealOpen.value = event;
        _activeDeadline =
            event.deadlineAt ?? DateTime.now().add(const Duration(seconds: 10));
        _updateTimerDerived();
        final team = snapshot.value.teams.firstWhereOrNull(
          (team) => team.members.any(
            (member) =>
                member.userId == currentUserId || member.id == youParticipantId,
          ),
        );
        questionSubPhase.value =
            event.eligibleTeamId == null || event.eligibleTeamId == team?.id
            ? QuestionSubPhase.stealActive
            : QuestionSubPhase.buzzedOther;
        isBuzzing.value = false;
      }),
    );

    _subscriptions.add(_socketService.onStealOpen.listen((event) {
      stealOpen.value = event;
      _activeDeadline = event.deadlineAt ??
          DateTime.now().add(const Duration(seconds: 10));
      _updateTimerDerived();
      questionSubPhase.value = QuestionSubPhase.stealActive;
      isBuzzing.value = false;
    }));

    _subscriptions.add(_socketService.onShootoutStart.listen((event) {
      shootoutStart.value = event;
      shootoutResult.value = null;
      hasSwiped.value = false;
      phase.value = GamePhase.shootout;
      _activeDeadline = event.deadlineAt ??
          DateTime.now().add(const Duration(seconds: 60));
      _updateTimerDerived();
    }));

    _subscriptions.add(_socketService.onShootoutResult.listen((event) {
      shootoutResult.value = event;
      if (event.teamScores.isNotEmpty) {
        _updateScores(event.teamScores);
      } else {
        if (event.teamAScoreVs != null && snapshot.value.teams.isNotEmpty) {
          teamScores[snapshot.value.teams[0].id] = event.teamAScoreVs!;
          teamScores['teamA'] = event.teamAScoreVs!;
        }
        if (event.teamBScoreVs != null && snapshot.value.teams.length > 1) {
          teamScores[snapshot.value.teams[1].id] = event.teamBScoreVs!;
          teamScores['teamB'] = event.teamBScoreVs!;
        }
      }
    }));

    _subscriptions.add(_socketService.onRoundCompleteEvent.listen((event) {
      roundComplete.value = event;
      isSubmittingAck.value = false;
      phase.value = GamePhase.roundComplete;
      _activeDeadline = event.deadlineAt;
      _updateTimerDerived();
      final scores = event.rawData['teamScores'];
      if (scores is Map<String, dynamic>) _updateScores(scores);
    }));

    _subscriptions.add(_socketService.onPowerEffect.listen((event) {
      _handlePowerEffect(event);
    }));

    _setupSocketMatchFinishedListener();
  }

  void _setupSocketMatchFinishedListener() {
    _socketService.socket?.on('match:finished', _onSocketMatchFinished);
    _socketService.socket?.on('match:error', _onSocketMatchError);
  }

  void _onSocketMatchError(dynamic data) {
    if (data is! Map || data['code'] != 'MATCH_GONE' || isClosed) return;
    _socketService.disconnect();
    GameModeSelectController.returnToLobby();
  }

  void _handleSnapshotRestore(
    GameMatchSnapshot snap, [
    Map<String, dynamic>? rawData,
  ]) {
    snapshot.value = snap;
    _initScoresFromSnapshot();
    final serverNow = snap.serverNow;
    if (serverNow != null) {
      _serverClockOffset = serverNow.difference(DateTime.now());
    }
    if (snap.you?.powerUsed == true) hasUsedPower.value = true;
    _activeDeadline = snap.deadlineAt;
    _updateTimerDerived();

    switch (snap.phase.toUpperCase()) {
      case 'FINISHED':
        if (rawData != null) _onSocketMatchFinished(rawData);
        return;
      case 'CANCELLED':
        _socketService.disconnect();
        GameModeSelectController.returnToLobby();
        return;
      case 'COUNTDOWN':
        final intro = GamePlayerIntroEvent.tryParse(rawData?['playerIntro']);
        if (intro != null) startPlayerIntro(intro);
        if (phase.value != GamePhase.intro) phase.value = GamePhase.countdown;
        return;
      case 'PLAYING':
        break;
      default:
        return;
    }

    final data = rawData ?? const <String, dynamic>{};
    final completed = data['roundComplete'];
    if (completed is Map<String, dynamic>) {
      final result = GameRoundCompleteEvent.fromJson(completed);
      roundComplete.value = result;
      phase.value = GamePhase.roundComplete;
      _activeDeadline = result.deadlineAt;
      return;
    }
    final intro = data['intro'];
    if (intro is Map<String, dynamic>) {
      currentIntro.value = GameRoundIntroEvent.fromJson(intro);
      phase.value = GamePhase.roundIntro;
      return;
    }

    final question = data['question'];
    if (question is Map<String, dynamic>) {
      final restored = GameQuestionEvent.fromJson(question);
      if (restored.roundId != currentQuestion.value?.roundId) {
        freeTextController.clear();
        freeTextAnswer.value = '';
      }
      currentQuestion.value = restored;
    }
    final shot = data['shootout'];
    if (shot is Map<String, dynamic>) {
      final restored = GameShootoutStartEvent.fromJson(shot);
      if (restored.roundId != shootoutStart.value?.roundId) {
        shootoutResult.value = null;
      }
      shootoutStart.value = restored;
      hasSwiped.value = false;
      phase.value = GamePhase.shootout;
      return;
    }

    if (currentQuestion.value == null) return;
    phase.value = GamePhase.question;
    isBuzzing.value = false;
    isSubmittingAnswer.value = false;
    final submitted = data['submitted'] == true;
    final buzzer = data['buzzWinner'];
    final team = snap.teams.firstWhereOrNull(
      (t) => t.members.any(
        (p) => p.id == youParticipantId || p.userId == currentUserId,
      ),
    );
    final buzzerTeamId = buzzer is Map ? buzzer['teamId'] : null;
    final buzzerId = buzzer is Map ? buzzer['participantId'] : null;
    final canBuzz = snap.you?.canBuzz == true;
    switch (data['roundPhase']) {
      case 'VOTE':
        votingTeamLabel.value = snap.teams
            .firstWhereOrNull((t) => t.id == buzzerTeamId)
            ?.label;
        isVoteSubmitted.value = submitted;
        questionSubPhase.value = team?.id != buzzerTeamId
            ? QuestionSubPhase.voteWaitingOtherTeam
            : submitted
            ? QuestionSubPhase.voteWaitingTeammates
            : QuestionSubPhase.votingActive;
      case 'ANSWER' when isQ2Defense:
        isFreeTextSubmitted.value = submitted;
        isWaitingOthers.value = submitted;
      case 'ANSWER':
        questionSubPhase.value = buzzerId == youParticipantId
            ? QuestionSubPhase.buzzedYou
            : QuestionSubPhase.buzzedOther;
      case 'BUZZ':
        final eligibleTeam = data['eligibleTeamId'];
        questionSubPhase.value = !canBuzz
            ? QuestionSubPhase.buzzedOther
            : eligibleTeam == null
            ? QuestionSubPhase.buzzerActive
            : QuestionSubPhase.stealActive;
    }
  }

  void _onSocketMatchFinished(dynamic data) {
    debugPrint('[GamePlayController] on match:finished -> $data');
    if (data is Map) {
      final event = GameMatchFinishedEvent.fromJson(
        Map<String, dynamic>.from(data),
        snapshot.value.teams,
      );
      matchFinished.value = event;
      phase.value = GamePhase.complete;
    }
  }

  void _handlePowerEffect(GamePowerEffectEvent event) {
    final isForYou = (event.userId != null && event.userId == currentUserId) ||
        (event.participantId != null && event.participantId == youParticipantId) ||
        questionSubPhase.value == QuestionSubPhase.buzzedYou;

    if (isForYou) {
      hasUsedPower.value = true;
      activePowerEffect.value = event;

      // Show power banner overlay (auto-dismiss for non-Harmony powers; Harmony stays until Ask for help or dismissed)
      showingPowerBanner.value = event;
      _bannerTimer?.cancel();
      if (event.powerCode.toUpperCase() != 'HARMONY') {
        _bannerTimer = Timer(const Duration(milliseconds: 2200), () {
          showingPowerBanner.value = null;
        });
      }

      // Apply effects matching plan
      if (event.removedOptions != null && event.removedOptions!.isNotEmpty) {
        removedOptionIndices.assignAll(event.removedOptions!);
      }
      if (event.deadlineAt != null) {
        _activeDeadline = event.deadlineAt;
        _updateTimerDerived();
      } else if (event.extraMs != null && event.extraMs! > 0) {
        _activeDeadline = (_activeDeadline ?? DateTime.now())
            .add(Duration(milliseconds: event.extraMs!));
        _updateTimerDerived();
      }
      if (event.hint != null && event.hint!.trim().isNotEmpty) {
        currentHint.value = event.hint!.trim();
      }
      if (event.weights != null && event.weights!.isNotEmpty) {
        prismWeights.assignAll(event.weights!);
      }
    }
  }

  void _updateScores(Map<String, dynamic> rawScores) {
    rawScores.forEach((k, v) {
      if (v is int) {
        teamScores[k] = v;
      } else if (v is Map) {
        final baskets = v['baskets'] ?? v['score_baskets'] ?? v['scoreBaskets'];
        final score = v['scoreVs'] ?? (int.tryParse('$baskets') ?? 0) * 3;
        final xp = int.tryParse('${v['xp']}');
        if (xp != null) teamScores['${k}_xp'] = xp;
        final kindness =
            v['kindness'] ?? v['score_kindness'] ?? v['scoreKindness'];
        teamScores[k] = (score is int) ? score : int.tryParse('$score') ?? 0;
        if (kindness != null) {
          final kindInt =
              (kindness is int) ? kindness : int.tryParse('$kindness') ?? 0;
          teamScores['${k}_kindness'] = kindInt;
        }
      }
    });
  }

  void _handleKindnessResult(GameKindnessResultEvent event) {
    if (event.scores.isNotEmpty) _updateScores(event.scores);
    final isMine =
        event.userId == currentUserId ||
        event.participantId == youParticipantId;
    if (!isMine) return;
    isSubmittingAnswer.value = false;
    isWaitingOthers.value = true;
    kindnessAwarded.value = event.kindnessDelta;
    showKindnessCelebration.value = event.kindnessDelta > 0;
  }

  void onFreeTextChanged(String text) {
    freeTextAnswer.value = text;
  }

  void onSubmitFreeText() {
    if (!_canSendAction) return;
    if (!canSubmitFreeText) return;
    final text = freeTextController.text.trim();
    if (text.isEmpty) return;

    isSubmittingAnswer.value = true;
    isFreeTextSubmitted.value = true;
    isWaitingOthers.value = true;

    final q = currentQuestion.value;
    if (q != null) {
      _socketService.submitAnswer(q.roundId, freeText: text);
    }
  }

  void onPlayTheShootTap() {
    showKindnessCelebration.value = false;
    if (!AppConfig.useMocks) return;
    final q = currentQuestion.value;
    _socketService.startMockShootout(
      roundId: q?.roundId ?? 'mock-shootout-q2',
      shooterParticipantId: youParticipantId,
      shooterName: currentUserNickname ?? 'Alex',
      roundType: 'Q2_DEFENSE',
    );
  }

  void _startClockTicker() {
    _clockTicker?.cancel();
    _clockTicker = Timer.periodic(const Duration(milliseconds: 250), (_) {
      _updateTimerDerived();
    });
  }

  void _updateTimerDerived() {
    final deadline = _activeDeadline;
    if (deadline == null) return;

    final diff = deadline
        .difference(DateTime.now().add(_serverClockOffset))
        .inMilliseconds;
    final diffSec = (diff / 1000).ceil();
    final remaining = diffSec > 0 ? diffSec : 0;
    secondsLeft.value = remaining;

    if (phase.value == GamePhase.countdown) {
      if (remaining > 0 && remaining <= 3) {
        countdownValue.value = remaining;
      } else if (remaining <= 0) {
        countdownValue.value = 1;
      }
    }

    final s = remaining;
    final formatted = '00:${s.toString().padLeft(2, '0')}';
    timerString.value = formatted;
    // NOTE: Rule: "No local timer auto-advance — server drives transitions."
    // We only update the visual clock digits.
  }

  void onBuzzTap() {
    final q = currentQuestion.value;
    if (q == null || isBuzzing.value || !_canSendAction) return;
    final stage = questionSubPhase.value;
    if (stage != QuestionSubPhase.buzzerActive &&
        stage != QuestionSubPhase.stealActive) {
      return;
    }
    isBuzzing.value = true;
    _socketService.buzz(q.roundId);
  }

  bool get _canSendAction =>
      AppConfig.useMocks || _socketService.isConnected.value;

  void onOptionTap(int index) {
    if (!_canSendAction) return;
    if (isQ4Finals) {
      onVoteOptionTap(index);
      return;
    }
    if (questionSubPhase.value != QuestionSubPhase.buzzedYou) return;
    if (isSubmittingAnswer.value) return;

    final q = currentQuestion.value;
    if (q == null) return;

    selectedOptionIndex.value = index;
    isSubmittingAnswer.value = true;
    _socketService.submitAnswer(q.roundId, optionIndex: index);
  }

  void onPassTap() {
    if (!_canSendAction) return;
    if (!canPass) return;
    final q = currentQuestion.value;
    if (q == null) return;
    hasPassed.value = true;
    serverCanPass.value = false;
    isSubmittingAnswer.value = true;
    _socketService.pass(q.roundId);
  }

  void simulateMockPass() {
    onPassTap();
  }

  void simulateMockTeammatePass() {
    final q = currentQuestion.value;
    if (q == null) return;
    _socketService.simulateMockTeammatePassToUser(roundId: q.roundId);
  }

  void simulateMockTeammateHelpRequest() {
    final q = currentQuestion.value;
    final helpReq = GameHelpRequestEvent(
      roundId: q?.roundId ?? 'mock-round-q3-1',
      fromUserId: 'user-samantha-8',
      fromNickname: 'Samantha',
      prompt: q?.prompt ?? 'Why might learning to play the violin be a rewarding hobby?',
      options: q?.options ?? const [
        'Develops musical skills and patience',
        'Guarantees becoming famous',
        'It means you never need to practice',
        'It makes everyone like the same music',
      ],
    );
    activeHelpRequest.value = helpReq;
  }

  void simulateMockTeammateSuggest({int optionIndex = 0}) {
    suggestedOptionIndex.value = optionIndex;
    suggestedByName.value = 'Mili';
  }

  void onOpenQuizTap() {
    if (!_canSendAction) return;
    final intro = currentIntro.value;
    final roundType = intro?.roundType ?? 'Q1_WARMUP';
    _socketService.ackIntro(roundType);
  }

  void onLeaveTap(BuildContext context) {
    GameLeaveConfirmModal.show(
      context: context,
      onConfirmLeave: () async {
        final matchId = snapshot.value.matchId;
        if (matchId.isNotEmpty && !await _socketService.leaveMatch(matchId)) {
          try {
            await _repository?.leaveMatch(matchId);
          } catch (_) {}
        }
        _socketService.disconnect();
        GameModeSelectController.returnToLobby();
      },
    );
  }

  void onSwipeShoot({required bool made}) {
    if (!isShooter || !_canSendAction) return;
    if (hasSwiped.value) return;
    final start = shootoutStart.value;
    if (start == null) return;

    hasSwiped.value = true;
    _socketService.submitShootoutSwipe(
      roundId: start.roundId,
      made: made,
      matchId: snapshot.value.matchId,
    );
  }

  void onPlayNextRoundTap() {
    if (!_canSendAction) return;
    if (isSubmittingAck.value) return;
    isSubmittingAck.value = true;
    final rc = roundComplete.value;
    final isFinalRound = isQ4Finals || (rc?.roundNumber != null && rc!.roundNumber >= 4);

    if (isFinalRound) {
      if (_socketService.socket != null && _socketService.isConnected.value) {
        _socketService.ackRoundComplete(
          matchId: snapshot.value.matchId,
          roundId: rc?.roundId,
        );
      } else {
        finishMockMatch();
        isSubmittingAck.value = false;
        return;
      }
    } else {
      _socketService.ackRoundComplete(
        matchId: snapshot.value.matchId,
        roundId: rc?.roundId,
      );
    }
  }

  void finishMockMatch({
    String? winnerTeamId,
    String? winnerTeamLabel,
    bool? isTie,
  }) {
    final teamAScore = getTeamScore(0);
    final teamBScore = getTeamScore(1);
    final teamACoins = getTeamCoins(0);
    final teamBCoins = getTeamCoins(1);

    final resolvedIsTie = isTie ??
        (winnerTeamId == null
            ? (teamAScore == teamBScore && teamACoins == teamBCoins)
            : false);

    String? resolvedWinnerId;
    String? resolvedWinnerLabel;

    if (!resolvedIsTie) {
      if (winnerTeamId != null && winnerTeamId.isNotEmpty) {
        resolvedWinnerId = winnerTeamId;
        resolvedWinnerLabel = winnerTeamLabel ??
            (winnerTeamId == (snapshot.value.teams.isNotEmpty ? snapshot.value.teams[0].id : 'team-single-1')
                ? getTeamLabel(0)
                : getTeamLabel(1));
      } else {
        if (teamAScore > teamBScore || (teamAScore == teamBScore && teamACoins > teamBCoins)) {
          resolvedWinnerId = snapshot.value.teams.isNotEmpty
              ? snapshot.value.teams[0].id
              : 'team-single-1';
          resolvedWinnerLabel = getTeamLabel(0);
        } else if (teamBScore > teamAScore || (teamAScore == teamBScore && teamBCoins > teamACoins)) {
          resolvedWinnerId = snapshot.value.teams.length > 1
              ? snapshot.value.teams[1].id
              : 'team-bot-2';
          resolvedWinnerLabel = getTeamLabel(1);
        } else {
          resolvedWinnerId = null;
          resolvedWinnerLabel = null;
        }
      }
    }

    final finished = GameMatchFinishedEvent(
      matchId: snapshot.value.matchId,
      winnerTeamId: resolvedIsTie ? null : resolvedWinnerId,
      winnerTeamLabel: resolvedIsTie ? null : resolvedWinnerLabel,
      isTie: resolvedIsTie || resolvedWinnerId == null,
      teamA: GameMatchFinishedTeam(
        id: snapshot.value.teams.isNotEmpty ? snapshot.value.teams[0].id : 'team-single-1',
        label: getTeamLabel(0),
        scoreVs: teamAScore,
        coins: teamACoins,
        xp: teamAScore > 0 ? 2 : 0,
        members: snapshot.value.teams.isNotEmpty ? snapshot.value.teams[0].members : [],
      ),
      teamB: GameMatchFinishedTeam(
        id: snapshot.value.teams.length > 1 ? snapshot.value.teams[1].id : 'team-bot-2',
        label: getTeamLabel(1),
        scoreVs: teamBScore,
        coins: teamBCoins,
        xp: teamBScore > 0 ? 2 : 0,
        members: snapshot.value.teams.length > 1 ? snapshot.value.teams[1].members : [],
      ),
    );

    matchFinished.value = finished;
    phase.value = GamePhase.complete;
  }

  void simulateMatchFinished({
    String? winnerTeamId,
    String? winnerTeamLabel,
    bool? isTie,
  }) {
    finishMockMatch(
      winnerTeamId: winnerTeamId,
      winnerTeamLabel: winnerTeamLabel,
      isTie: isTie,
    );
  }

  void simulatePeerLeft({
    String? userId,
    String? nickname,
    String? avatarUrl,
  }) {
    final opponent = snapshot.value.teams.length > 1 &&
            snapshot.value.teams[1].members.isNotEmpty
        ? snapshot.value.teams[1].members.first
        : null;

    final peerEvent = GamePeerLeftEvent(
      userId: userId ?? opponent?.userId ?? 'bot-user',
      nickname: nickname ?? opponent?.nickname ?? 'Practice Bot',
      avatarUrl: avatarUrl ?? opponent?.avatarUrl,
    );
    showPeerLeftToast(peerEvent);
  }

  void simulateForfeit({
    String? winningTeamId,
    String? winningTeamLabel,
  }) {
    final youTeamId = snapshot.value.teams.isNotEmpty
        ? snapshot.value.teams[0].id
        : 'team-single-1';
    final youTeamLabel = getTeamLabel(0);

    finishMockMatch(
      winnerTeamId: winningTeamId ?? youTeamId,
      winnerTeamLabel: winningTeamLabel ?? youTeamLabel,
      isTie: false,
    );
  }

  void simulateMockDrop({Duration gracePeriod = const Duration(seconds: 15)}) {
    _socketService.isConnected.value = false;
    _mockGraceTimer?.cancel();
    _mockGraceTimer = Timer(gracePeriod, () {
      simulatePeerLeft();
    });
  }

  void simulateMockReconnect([GameMatchSnapshot? customSnapshot, Map<String, dynamic>? rawData]) {
    _mockGraceTimer?.cancel();
    _socketService.isConnected.value = true;
    if (customSnapshot != null) {
      _handleSnapshotRestore(customSnapshot, rawData);
    } else {
      _handleSnapshotRestore(snapshot.value, rawData);
    }
  }

  /// Queues badges for this match, once per badge id (D72).
  @visibleForTesting
  void onBadgeEarned(GameBadgeEarnedEvent event) {
    if (isClosed) return;
    final matchId = event.matchId;
    if (matchId != null && matchId != snapshot.value.matchId) return;
    final fresh =
        event.badges.where((badge) => _seenBadgeIds.add(badge.id)).toList();
    if (fresh.isEmpty) return;
    pendingBadges.addAll(fresh);
    if (_badgeRevealReady) _drainBadges();
  }

  void _onResultsShown() {
    if (_badgeRevealReady || _badgeRevealTimer != null) return;
    _badgeRevealTimer = Timer(badgeRevealDelay, () {
      _badgeRevealTimer = null;
      _badgeRevealReady = true;
      _drainBadges();
    });
  }

  /// Shows waiting badges one at a time. A second call while cards are
  /// showing joins the same run, and badges queued meanwhile are included.
  Future<void> _drainBadges() {
    return _badgeDrain ??= () async {
      try {
        while (pendingBadges.isNotEmpty && !isClosed) {
          final badge = pendingBadges.removeAt(0);
          try {
            await _badgePresenter(badge);
          } catch (e) {
            debugPrint('[GamePlayController] badge card failed: $e');
          }
        }
      } finally {
        _badgeDrain = null;
      }
    }();
  }

  static Future<void> _showBadgeCard(BadgeModel badge) async {
    final context = Get.overlayContext ?? Get.context;
    if (context == null) return;
    await showBadgeNotificationDialog(context, badge: badge);
  }

  Future<void> onBackToLobby() async {
    if (_leavingToLobby) return;
    _leavingToLobby = true;
    _badgeRevealTimer?.cancel();
    _badgeRevealTimer = null;
    _badgeRevealReady = true;
    await _drainBadges();
    if (isClosed) return;

    _socketService.disconnect();

    GameModeSelectController.returnToLobby();
  }

  void onLeaderboardTap() {
    Get.toNamed(Routes.LEADERBOARD);
  }

  void onPowersTap(BuildContext context) {
    GamePowerWingsSheet.show(
      context: context,
      isQ3: isQ3Hobby,
      snapshot: snapshot.value,
      currentUserId: currentUserId,
      youParticipantId: youParticipantId,
    );
  }

  int getTeamXp(int teamIndex) {
    final teams = snapshot.value.teams;
    if (teamIndex >= teams.length) return 0;
    final team = teams[teamIndex];
    return teamScores['${team.id}_xp'] ?? team.scoreXp;
  }

  int getTeamScore(int teamIndex) {
    final teams = snapshot.value.teams;
    if (teamIndex < teams.length) {
      final t = teams[teamIndex];
      if (teamScores.containsKey(t.id)) {
        return teamScores[t.id]!;
      }
      if (teamIndex == 0 && teamScores.containsKey('teamA')) {
        return teamScores['teamA']!;
      }
      if (teamIndex == 1 && teamScores.containsKey('teamB')) {
        return teamScores['teamB']!;
      }
      return t.scoreBaskets * 3;
    }
    return 0;
  }

  String getTeamLabel(int teamIndex) {
    final teams = snapshot.value.teams;
    if (teamIndex < teams.length) {
      return teams[teamIndex].label;
    }
    return teamIndex == 0 ? 'Team A' : 'Team B';
  }

  bool isTeamActive(int teamIndex) {
    final teams = snapshot.value.teams;
    if (teamIndex >= teams.length) return false;
    final team = teams[teamIndex];

    if (isQ4Finals) {
      if (votingTeamLabel.value != null && votingTeamLabel.value!.isNotEmpty) {
        return team.label.toLowerCase() == votingTeamLabel.value!.toLowerCase();
      }
      if (questionSubPhase.value == QuestionSubPhase.votingActive) {
        return team.members.any((m) => m.userId == currentUserId || m.id == youParticipantId);
      }
      if (questionSubPhase.value == QuestionSubPhase.voteWaitingOtherTeam) {
        return !team.members.any((m) => m.userId == currentUserId || m.id == youParticipantId);
      }
    }

    if (questionSubPhase.value == QuestionSubPhase.buzzedYou) {
      // You are active -> check if you belong to this team
      return team.members.any((m) => m.userId == currentUserId || m.id == youParticipantId);
    } else if (questionSubPhase.value == QuestionSubPhase.buzzedOther) {
      final bw = buzzWinner.value;
      if (bw != null) {
        return team.members.any((m) => m.userId == bw.userId || m.id == bw.participantId);
      }
      final w = waiting.value;
      if (w != null && w.teamLabel != null) {
        return team.label.toLowerCase() == w.teamLabel!.toLowerCase();
      }
      return teamIndex == 1; // Default opponent
    }
    return false;
  }

  @override
  void onClose() {
    try {
      _socketService.socket?.off('match:finished', _onSocketMatchFinished);
      _socketService.socket?.off('match:error', _onSocketMatchError);
    } catch (_) {}
    _clockTicker?.cancel();
    _introTicker?.cancel();
    _announcer.dispose();
    _badgeRevealTimer?.cancel();
    _matchFinishedWorker?.dispose();
    _bannerTimer?.cancel();
    _peerLeftTimer?.cancel();
    _mockGraceTimer?.cancel();
    freeTextController.dispose();
    for (final sub in _subscriptions) {
      sub.cancel();
    }
    super.onClose();
  }
}
