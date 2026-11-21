import 'dart:math' as math;
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';

/// Text similarity and metadata matching ranker.
class MatchRanker {
  static final _punctuationRegex =
      RegExp(r'''[.,\/#!$%\^&\*;:{}=\-_`~()\[\]'"?]''');

  /// Normalizes a string for comparison: lowercase, stripped punctuation, normalized whitespace.
  static String normalize(String s) {
    return s
        .toLowerCase()
        .replaceAll(_punctuationRegex, ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// Computes the Sørensen–Dice coefficient on character bigrams.
  static double diceCoefficient(String a, String b) {
    final normA = normalize(a);
    final normB = normalize(b);
    if (normA.isEmpty && normB.isEmpty) return 1.0;
    if (normA.isEmpty || normB.isEmpty) return 0.0;
    if (normA == normB) return 1.0;

    final bigramsA = <String, int>{};
    for (int i = 0; i < normA.length - 1; i++) {
      final bigram = normA.substring(i, i + 2);
      bigramsA[bigram] = (bigramsA[bigram] ?? 0) + 1;
    }

    final bigramsB = <String, int>{};
    for (int i = 0; i < normB.length - 1; i++) {
      final bigram = normB.substring(i, i + 2);
      bigramsB[bigram] = (bigramsB[bigram] ?? 0) + 1;
    }

    int intersection = 0;
    for (final entry in bigramsA.entries) {
      if (bigramsB.containsKey(entry.key)) {
        intersection += math.min(entry.value, bigramsB[entry.key]!);
      }
    }

    final totalBigrams = (normA.length - 1) + (normB.length - 1);
    if (totalBigrams <= 0) {
      return normA == normB ? 1.0 : 0.0;
    }
    return (2.0 * intersection) / totalBigrams;
  }

  /// Computes token set overlap ratio.
  static double tokenOverlap(String a, String b) {
    final tokensA = normalize(a).split(' ').where((t) => t.isNotEmpty).toSet();
    final tokensB = normalize(b).split(' ').where((t) => t.isNotEmpty).toSet();
    if (tokensA.isEmpty || tokensB.isEmpty) return 0.0;

    final intersection = tokensA.intersection(tokensB).length;
    return (2.0 * intersection) / (tokensA.length + tokensB.length);
  }

  /// Computes combined string similarity using the maximum of bigram and token overlap.
  static double stringSimilarity(String a, String b) {
    final dice = diceCoefficient(a, b);
    final token = tokenOverlap(a, b);
    return math.max(dice, token);
  }

  /// Calculates a ranking score for [candidate] against the search parameters.
  static double calculateScore(
    AudioMatchCandidate candidate, {
    required String queryTitle,
    String? queryArtist,
    String? queryAlbum,
  }) {
    final normQueryTitle = normalize(queryTitle);
    final normCandTitle = normalize(candidate.title);

    final titleSim = stringSimilarity(queryTitle, candidate.title);
    double score = 0.0;

    if (queryArtist != null && queryArtist.trim().isNotEmpty) {
      final artistSim = candidate.artist != null
          ? stringSimilarity(queryArtist, candidate.artist!)
          : 0.0;
      score = titleSim * 0.55 + artistSim * 0.35;

      // Exact title and artist match bonuses
      if (normQueryTitle.isNotEmpty && normQueryTitle == normCandTitle) {
        score += 0.05;
      }
      if (candidate.artist != null &&
          normalize(queryArtist) == normalize(candidate.artist!)) {
        score += 0.05;
      }
    } else {
      score = titleSim * 0.85;
      if (normQueryTitle.isNotEmpty && normQueryTitle == normCandTitle) {
        score += 0.15;
      }
    }

    if (queryAlbum != null &&
        queryAlbum.trim().isNotEmpty &&
        candidate.album != null) {
      final albumSim = stringSimilarity(queryAlbum, candidate.album!);
      score += albumSim * 0.05;
    }

    // Small bonus for presence of cover art and lyrics
    if (candidate.hasCover) score += 0.03;
    if (candidate.hasLyrics) score += 0.03;

    return score.clamp(0.0, 1.0);
  }

  /// Resolves the confidence level based on score.
  static MatchConfidence resolveConfidence(double score) {
    if (score >= 0.70) return MatchConfidence.high;
    if (score >= 0.40) return MatchConfidence.medium;
    return MatchConfidence.low;
  }

  /// Ranks candidates descending by relevance score.
  static List<AudioMatchCandidate> rank(
    List<AudioMatchCandidate> candidates, {
    required String queryTitle,
    String? queryArtist,
    String? queryAlbum,
  }) {
    final scored = candidates.map((c) {
      final s = calculateScore(
        c,
        queryTitle: queryTitle,
        queryArtist: queryArtist,
        queryAlbum: queryAlbum,
      );
      final conf = resolveConfidence(s);
      return c.copyWith(score: s, confidence: conf);
    }).toList();

    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored;
  }
}
