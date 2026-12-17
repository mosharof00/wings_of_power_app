import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

/// Plays the jersey-number clip for a player intro card (D73). There is no
/// TTS and there are no other announcer lines.
abstract class IntroAnnouncer {
  Future<void> announce(int? jerseyNumber);
  void dispose();
}

/// Plays `assets/audio/announcer/number_{n}.m4a` (or `.mp3`) when that clip
/// is bundled. Missing clips are skipped silently, so the cards work before
/// the client's recordings arrive.
class AssetIntroAnnouncer implements IntroAnnouncer {
  AssetIntroAnnouncer({AssetBundle? bundle}) : _bundle = bundle ?? rootBundle;

  static const folder = 'assets/audio/announcer';

  final AssetBundle _bundle;
  AudioPlayer? _player;
  Future<Set<String>>? _assets;

  /// The bundled clip for [jerseyNumber], or null when there is none.
  Future<String?> clipFor(int? jerseyNumber) async {
    if (jerseyNumber == null) return null;
    final assets = await (_assets ??= _loadAssets());
    for (final ext in const ['m4a', 'mp3']) {
      final path = '$folder/number_$jerseyNumber.$ext';
      if (assets.contains(path)) return path;
    }
    return null;
  }

  Future<Set<String>> _loadAssets() async {
    try {
      final manifest = await AssetManifest.loadFromAssetBundle(_bundle);
      return manifest.listAssets().where((a) => a.startsWith(folder)).toSet();
    } catch (e) {
      debugPrint('[IntroAnnouncer] no asset manifest: $e');
      return const {};
    }
  }

  @override
  Future<void> announce(int? jerseyNumber) async {
    final clip = await clipFor(jerseyNumber);
    if (clip == null) return;
    try {
      final player = _player ??= AudioPlayer();
      await player.stop();
      await player.setAsset(clip);
      // Not awaited: play() completes only when the clip ends.
      player.play();
    } catch (e) {
      debugPrint('[IntroAnnouncer] could not play $clip: $e');
    }
  }

  @override
  void dispose() {
    _player?.dispose();
    _player = null;
  }
}
