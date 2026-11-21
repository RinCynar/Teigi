import 'dart:math' as math;
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';

/// Ranks online metadata match candidates based on string similarity with target audio tags.
class MatchRanker {
  /// Computes a normalized similarity score (0.0 to 1.0) between target query and candidate.
  static double computeScore({
    required String targetTitle,
    String? targetArtist,
    String? targetAlbum,
    required AudioMatchCandidate candidate,
  }) {
    final titleSim = diceBigramSimilarity(targetTitle, candidate.title);

    double artistSim = 0.5; // neutral if not provided
    if (targetArtist != null && targetArtist.trim().isNotEmpty) {
      if (candidate.artist != null && candidate.artist!.trim().isNotEmpty) {
        artistSim = diceBigramSimilarity(targetArtist, candidate.artist!);
      } else {
        artistSim = 0.2;
      }
    }

    double albumSim = 0.5; // neutral if not provided
    if (targetAlbum != null && targetAlbum.trim().isNotEmpty) {
      if (candidate.album != null && candidate.album!.trim().isNotEmpty) {
        albumSim = diceBigramSimilarity(targetAlbum, candidate.album!);
      } else {
        albumSim = 0.3;
      }
    }

    // Exact title bonus
    double exactBonus = 0.0;
    if (_normalize(targetTitle) == _normalize(candidate.title)) {
      exactBonus = 0.1;
    }

    // Weighted combination
    double composite =
        (titleSim * 0.6) + (artistSim * 0.3) + (albumSim * 0.1) + exactBonus;
    return math.max(0.0, math.min(1.0, composite));
  }

  /// Ranks candidates in descending order of similarity score and assigns confidence tiers.
  static List<AudioMatchCandidate> rank({
    required String targetTitle,
    String? targetArtist,
    String? targetAlbum,
    required List<AudioMatchCandidate> candidates,
  }) {
    final scored = candidates.map((c) {
      final score = computeScore(
        targetTitle: targetTitle,
        targetArtist: targetArtist,
        targetAlbum: targetAlbum,
        candidate: c,
      );

      final MatchConfidence conf;
      if (score >= 0.85) {
        conf = MatchConfidence.high;
      } else if (score >= 0.60) {
        conf = MatchConfidence.medium;
      } else {
        conf = MatchConfidence.low;
      }

      return c.copyWith(score: score, confidence: conf);
    }).toList();

    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored;
  }

  /// Computes Sørensen-Dice coefficient over bigrams of two normalized strings.
  static double diceBigramSimilarity(String a, String b) {
    final normA = _normalize(a);
    final normB = _normalize(b);

    if (normA.isEmpty && normB.isEmpty) return 1.0;
    if (normA.isEmpty || normB.isEmpty) return 0.0;
    if (normA == normB) return 1.0;

    final bigramsA = _getBigrams(normA);
    final bigramsB = _getBigrams(normB);

    if (bigramsA.isEmpty || bigramsB.isEmpty) {
      return normA == normB ? 1.0 : 0.0;
    }

    int intersection = 0;
    final bCopy = List<String>.from(bigramsB);
    for (final bg in bigramsA) {
      final idx = bCopy.indexOf(bg);
      if (idx != -1) {
        intersection++;
        bCopy.removeAt(idx);
      }
    }

    return (2.0 * intersection) / (bigramsA.length + bigramsB.length);
  }

  static List<String> _getBigrams(String s) {
    if (s.length < 2) return [s];
    final bigrams = <String>[];
    for (int i = 0; i < s.length - 1; i++) {
      bigrams.add(s.substring(i, i + 2));
    }
    return bigrams;
  }

  static String _normalize(String s) {
    return s
        .toLowerCase()
        .replaceAll(RegExp(r'''[.,\/#!$%\^&\*;:{}=\-_`~()\[\]'"]'''), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }
}
