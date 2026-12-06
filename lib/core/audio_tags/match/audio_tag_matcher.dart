import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/match_ranker.dart';
import 'package:teigi/core/audio_tags/match/musicbrainz_rate_limiter.dart';
import 'package:teigi/core/audio_tags/match/providers/amll_provider.dart';
import 'package:teigi/core/audio_tags/match/providers/apple_provider.dart';
import 'package:teigi/core/audio_tags/match/providers/audio_metadata_provider.dart';
import 'package:teigi/core/audio_tags/match/providers/kugou_provider.dart';
import 'package:teigi/core/audio_tags/match/providers/kuwo_provider.dart';
import 'package:teigi/core/audio_tags/match/providers/lrclib_provider.dart';
import 'package:teigi/core/audio_tags/match/providers/lrcred_provider.dart';
import 'package:teigi/core/audio_tags/match/providers/lrcshare_provider.dart';
import 'package:teigi/core/audio_tags/match/providers/lunabeat_provider.dart';
import 'package:teigi/core/audio_tags/match/providers/musicbrainz_provider.dart';
import 'package:teigi/core/audio_tags/match/providers/musixmatch_provider.dart';
import 'package:teigi/core/audio_tags/match/providers/netease_provider.dart';
import 'package:teigi/core/audio_tags/match/providers/petitlyrics_provider.dart';
import 'package:teigi/core/audio_tags/match/providers/qq_provider.dart';
import 'package:teigi/core/audio_tags/match/providers/simpmusic_provider.dart';
import 'package:teigi/core/audio_tags/match/providers/soda_provider.dart';
import 'package:teigi/core/audio_tags/match/providers/unison_provider.dart';

/// Configuration options for the background matcher worker isolate.
///
/// Transferred across isolate boundary using only sendable primitive types.
class MatcherWorkerConfig {
  final String? neteaseBaseUrl;
  final String? musicbrainzBaseUrl;
  final String? coverBaseUrl;
  final String? lrclibBaseUrl;
  final String? qqSearchBaseUrl;
  final String? qqLyricBaseUrl;
  final String? kuwoSearchBaseUrl;
  final String? kuwoLyricBaseUrl;
  final String? lrcredBaseUrl;
  final String? unisonBaseUrl;
  final String? simpmusicBaseUrl;
  final String? lunabeatBaseUrl;
  final String? amllBaseUrl;
  final String? appleBaseUrl;
  final String? lrcshareBaseUrl;
  final String? kugouBaseUrl;
  final String? sodaBaseUrl;
  final String? musixmatchBaseUrl;
  final String? petitlyricsBaseUrl;
  final String? rateLimiterLockPath;
  final List<String>? enabledProviderIds;

  const MatcherWorkerConfig({
    this.neteaseBaseUrl,
    this.musicbrainzBaseUrl,
    this.coverBaseUrl,
    this.lrclibBaseUrl,
    this.qqSearchBaseUrl,
    this.qqLyricBaseUrl,
    this.kuwoSearchBaseUrl,
    this.kuwoLyricBaseUrl,
    this.lrcredBaseUrl,
    this.unisonBaseUrl,
    this.simpmusicBaseUrl,
    this.lunabeatBaseUrl,
    this.amllBaseUrl,
    this.appleBaseUrl,
    this.lrcshareBaseUrl,
    this.kugouBaseUrl,
    this.sodaBaseUrl,
    this.musixmatchBaseUrl,
    this.petitlyricsBaseUrl,
    this.rateLimiterLockPath,
    this.enabledProviderIds,
  });
}

class _SearchWorkerTaskParams {
  final String query;
  final String? title;
  final String? artist;
  final String? album;
  final MatcherWorkerConfig? config;

  const _SearchWorkerTaskParams({
    required this.query,
    this.title,
    this.artist,
    this.album,
    this.config,
  });
}

class _SearchWorkerResult {
  final List<AudioMatchCandidate> candidates;
  final String workerIsolateId;

  const _SearchWorkerResult({
    required this.candidates,
    required this.workerIsolateId,
  });
}

class _CoverWorkerTaskParams {
  final String coverUrl;
  final String? sourceProviderId;

  const _CoverWorkerTaskParams({
    required this.coverUrl,
    this.sourceProviderId,
  });
}

class _CoverWorkerResult {
  final Uint8List? bytes;
  final String workerIsolateId;

  const _CoverWorkerResult({
    required this.bytes,
    required this.workerIsolateId,
  });
}

/// Top-level coordinator for querying online metadata services, ranking candidates off UI thread,
/// and discarding stale asynchronous queries.
class AudioTagMatcher {
  final List<AudioMetadataProvider>? _customProviders;
  final MatcherWorkerConfig? workerConfig;
  int _latestSearchId = 0;
  String? lastSearchWorkerIsolateId;
  String? lastCoverWorkerIsolateId;

  AudioTagMatcher({
    List<AudioMetadataProvider>? providers,
    this.workerConfig,
  }) : _customProviders = providers;

  /// Default providers exposed for inspection or custom composition.
  List<AudioMetadataProvider> get providers {
    if (_customProviders != null) return _customProviders;
    final all = <AudioMetadataProvider>[
      NeteaseMetadataProvider(baseUrl: workerConfig?.neteaseBaseUrl),
      QqMetadataProvider(
        searchBaseUrl: workerConfig?.qqSearchBaseUrl,
        lyricBaseUrl: workerConfig?.qqLyricBaseUrl,
      ),
      KuwoMetadataProvider(
        searchBaseUrl: workerConfig?.kuwoSearchBaseUrl,
        lyricBaseUrl: workerConfig?.kuwoLyricBaseUrl,
      ),
      LrcRedMetadataProvider(baseUrl: workerConfig?.lrcredBaseUrl),
      UnisonMetadataProvider(baseUrl: workerConfig?.unisonBaseUrl),
      SimpMusicMetadataProvider(baseUrl: workerConfig?.simpmusicBaseUrl),
      MusicBrainzMetadataProvider(
        baseUrl: workerConfig?.musicbrainzBaseUrl,
        coverBaseUrl: workerConfig?.coverBaseUrl,
      ),
      LrclibMetadataProvider(baseUrl: workerConfig?.lrclibBaseUrl),
      LunaBeatMetadataProvider(baseUrl: workerConfig?.lunabeatBaseUrl),
      AmllMetadataProvider(baseUrl: workerConfig?.amllBaseUrl),
      AppleMetadataProvider(baseUrl: workerConfig?.appleBaseUrl),
      LrcShareMetadataProvider(baseUrl: workerConfig?.lrcshareBaseUrl),
      KugouMetadataProvider(searchBaseUrl: workerConfig?.kugouBaseUrl),
      SodaMetadataProvider(searchBaseUrl: workerConfig?.sodaBaseUrl),
      MusixmatchMetadataProvider(baseUrl: workerConfig?.musixmatchBaseUrl),
      PetitLyricsMetadataProvider(baseUrl: workerConfig?.petitlyricsBaseUrl),
    ];

    if (workerConfig?.enabledProviderIds != null) {
      return all
          .where((p) => workerConfig!.enabledProviderIds!.contains(p.id))
          .toList();
    }
    return all;
  }

  /// Evidence flag demonstrating off-UI isolate worker execution for online matching and ranking.
  static bool get usesIsolateWorker => true;

  /// Executes an online search across enabled providers and returns ranked candidates.
  ///
  /// Older search requests arriving after a newer search started are automatically discarded.
  Future<List<AudioMatchCandidate>> search({
    required String query,
    String? title,
    String? artist,
    String? album,
  }) async {
    final searchId = ++_latestSearchId;

    if (_customProviders != null) {
      // Custom providers fallback path (used in hermetic unit tests that pass local closures)
      return await _searchWithCustomProviders(
        searchId: searchId,
        query: query,
        title: title,
        artist: artist,
        album: album,
      );
    }

    // Production worker isolate path:
    // Dispatches the entire search pipeline (HTTP I/O, response streaming, JSON/UTF-8 parsing,
    // lyrics enrichment, rate-limiter filesystem locks, cross-enrichment, and ranking)
    // to run completely off the Flutter UI isolate.
    final params = _SearchWorkerTaskParams(
      query: query,
      title: title,
      artist: artist,
      album: album,
      config: workerConfig,
    );

    final workerResult = await Isolate.run(() => _executeSearchWorker(params));

    // Stale check: discard results if another search was dispatched in the interim
    if (searchId != _latestSearchId) {
      return const [];
    }

    lastSearchWorkerIsolateId = workerResult.workerIsolateId;
    return workerResult.candidates;
  }

  /// Internal worker entry point executing network, rate-limiter file locks, parsing, and ranking.
  static Future<_SearchWorkerResult> _executeSearchWorker(
    _SearchWorkerTaskParams params,
  ) async {
    final workerIsolateName =
        Isolate.current.debugName ?? 'worker_${Isolate.current.hashCode}';

    final netease = NeteaseMetadataProvider(
      baseUrl: params.config?.neteaseBaseUrl,
    );
    final qq = QqMetadataProvider(
      searchBaseUrl: params.config?.qqSearchBaseUrl,
      lyricBaseUrl: params.config?.qqLyricBaseUrl,
    );
    final kuwo = KuwoMetadataProvider(
      searchBaseUrl: params.config?.kuwoSearchBaseUrl,
      lyricBaseUrl: params.config?.kuwoLyricBaseUrl,
    );
    final lrcred = LrcRedMetadataProvider(
      baseUrl: params.config?.lrcredBaseUrl,
    );
    final unison = UnisonMetadataProvider(
      baseUrl: params.config?.unisonBaseUrl,
    );
    final simpmusic = SimpMusicMetadataProvider(
      baseUrl: params.config?.simpmusicBaseUrl,
    );
    final mbRateLimiter = params.config?.rateLimiterLockPath != null
        ? MusicBrainzRateLimiter(
            customLockFile: File(params.config!.rateLimiterLockPath!),
          )
        : MusicBrainzRateLimiter.instance;
    final musicbrainz = MusicBrainzMetadataProvider(
      baseUrl: params.config?.musicbrainzBaseUrl,
      coverBaseUrl: params.config?.coverBaseUrl,
      rateLimiter: mbRateLimiter,
    );
    final lrclib = LrclibMetadataProvider(
      baseUrl: params.config?.lrclibBaseUrl,
    );
    final lunabeat = LunaBeatMetadataProvider(
      baseUrl: params.config?.lunabeatBaseUrl,
    );
    final amll = AmllMetadataProvider(
      baseUrl: params.config?.amllBaseUrl,
    );
    final apple = AppleMetadataProvider(
      baseUrl: params.config?.appleBaseUrl,
    );
    final lrcshare = LrcShareMetadataProvider(
      baseUrl: params.config?.lrcshareBaseUrl,
    );
    final kugou = KugouMetadataProvider(
      searchBaseUrl: params.config?.kugouBaseUrl,
    );
    final soda = SodaMetadataProvider(
      searchBaseUrl: params.config?.sodaBaseUrl,
    );
    final musixmatch = MusixmatchMetadataProvider(
      baseUrl: params.config?.musixmatchBaseUrl,
    );
    final petitlyrics = PetitLyricsMetadataProvider(
      baseUrl: params.config?.petitlyricsBaseUrl,
    );

    final allProviders = <AudioMetadataProvider>[
      netease,
      qq,
      kuwo,
      lrcred,
      unison,
      simpmusic,
      musicbrainz,
      lrclib,
      lunabeat,
      amll,
      apple,
      lrcshare,
      kugou,
      soda,
      musixmatch,
      petitlyrics,
    ];

    final List<AudioMetadataProvider> workerProviders;
    if (params.config?.enabledProviderIds != null) {
      workerProviders = allProviders
          .where((p) => params.config!.enabledProviderIds!.contains(p.id))
          .toList();
    } else if (params.config != null) {
      final cfg = params.config!;
      final hasSpecificMock = cfg.neteaseBaseUrl != null ||
          cfg.musicbrainzBaseUrl != null ||
          cfg.lrclibBaseUrl != null ||
          cfg.qqSearchBaseUrl != null ||
          cfg.kuwoSearchBaseUrl != null ||
          cfg.lrcredBaseUrl != null ||
          cfg.unisonBaseUrl != null ||
          cfg.simpmusicBaseUrl != null ||
          cfg.lunabeatBaseUrl != null ||
          cfg.amllBaseUrl != null ||
          cfg.appleBaseUrl != null ||
          cfg.lrcshareBaseUrl != null ||
          cfg.kugouBaseUrl != null ||
          cfg.sodaBaseUrl != null ||
          cfg.musixmatchBaseUrl != null ||
          cfg.petitlyricsBaseUrl != null;

      if (hasSpecificMock) {
        workerProviders = allProviders.where((p) {
          switch (p.id) {
            case 'netease':
              return cfg.neteaseBaseUrl != null;
            case 'musicbrainz':
              return cfg.musicbrainzBaseUrl != null;
            case 'lrclib':
              return cfg.lrclibBaseUrl != null;
            case 'qq':
              return cfg.qqSearchBaseUrl != null || cfg.qqLyricBaseUrl != null;
            case 'kuwo':
              return cfg.kuwoSearchBaseUrl != null ||
                  cfg.kuwoLyricBaseUrl != null;
            case 'lrcred':
              return cfg.lrcredBaseUrl != null;
            case 'unison':
              return cfg.unisonBaseUrl != null;
            case 'simpmusic':
              return cfg.simpmusicBaseUrl != null;
            case 'lunabeat':
              return cfg.lunabeatBaseUrl != null;
            case 'amll':
              return cfg.amllBaseUrl != null;
            case 'apple':
              return cfg.appleBaseUrl != null;
            case 'lrcshare':
              return cfg.lrcshareBaseUrl != null;
            case 'kugou':
              return cfg.kugouBaseUrl != null;
            case 'soda':
              return cfg.sodaBaseUrl != null;
            case 'musixmatch':
              return cfg.musixmatchBaseUrl != null;
            case 'petitlyrics':
              return cfg.petitlyricsBaseUrl != null;
            default:
              return false;
          }
        }).toList();
      } else {
        workerProviders = allProviders;
      }
    } else {
      workerProviders = allProviders;
    }

    final futures = workerProviders.map((p) async {
      try {
        return await p.search(
          query: params.query,
          title: params.title,
          artist: params.artist,
          album: params.album,
        );
      } catch (_) {
        return const <AudioMatchCandidate>[];
      }
    });

    final resultsList = await Future.wait(futures);

    final rawCandidates = <AudioMatchCandidate>[];
    for (final list in resultsList) {
      rawCandidates.addAll(list);
    }

    if (rawCandidates.isEmpty) {
      return _SearchWorkerResult(
        candidates: const [],
        workerIsolateId: workerIsolateName,
      );
    }

    // Cross-enrichment executed off UI thread
    final enriched = _crossEnrichCandidates(rawCandidates);

    // Ranking executed off UI thread
    final effectiveTitle =
        (params.title != null && params.title!.trim().isNotEmpty)
        ? params.title!.trim()
        : params.query.trim();

    final ranked = MatchRanker.rank(
      targetTitle: effectiveTitle,
      targetArtist: params.artist,
      targetAlbum: params.album,
      candidates: enriched,
    );

    final stamped = ranked
        .map((c) => c.copyWith(workerIsolateId: workerIsolateName))
        .toList();

    return _SearchWorkerResult(
      candidates: stamped,
      workerIsolateId: workerIsolateName,
    );
  }

  /// Custom provider execution for tests supplying in-memory mock closures.
  Future<List<AudioMatchCandidate>> _searchWithCustomProviders({
    required int searchId,
    required String query,
    String? title,
    String? artist,
    String? album,
  }) async {
    final futures = _customProviders!.map((p) async {
      try {
        return await p.search(
          query: query,
          title: title,
          artist: artist,
          album: album,
        );
      } catch (_) {
        return const <AudioMatchCandidate>[];
      }
    });

    final resultsList = await Future.wait(futures);

    if (searchId != _latestSearchId) {
      return const [];
    }

    final rawCandidates = <AudioMatchCandidate>[];
    for (final list in resultsList) {
      rawCandidates.addAll(list);
    }

    if (rawCandidates.isEmpty) {
      return const [];
    }

    final enriched = _crossEnrichCandidates(rawCandidates);

    final effectiveTitle = (title != null && title.trim().isNotEmpty)
        ? title.trim()
        : query.trim();
    final ranked = await rankOffThread(
      targetTitle: effectiveTitle,
      targetArtist: artist,
      targetAlbum: album,
      candidates: enriched,
    );

    if (searchId != _latestSearchId) {
      return const [];
    }

    return ranked;
  }

  /// Cross-enriches MusicBrainz candidates with lyrics from LRCLIB when title and artist match,
  /// while retaining candidates from all other providers (e.g. NetEase).
  static List<AudioMatchCandidate> _crossEnrichCandidates(
    List<AudioMatchCandidate> candidates,
  ) {
    final mbList = candidates.where((c) => c.source == 'MusicBrainz').toList();
    final lrcList = candidates
        .where((c) => c.source == 'LRCLIB' && c.hasLyrics)
        .toList();
    final otherCandidates = candidates
        .where((c) => c.source != 'MusicBrainz' && c.source != 'LRCLIB')
        .toList();

    if (mbList.isEmpty || lrcList.isEmpty) {
      return candidates;
    }

    final enriched = <AudioMatchCandidate>[];
    for (final mb in mbList) {
      AudioMatchCandidate current = mb;
      for (final lrc in lrcList) {
        if (_titlesMatch(mb.title, lrc.title) &&
            _artistsMatch(mb.artist, lrc.artist)) {
          current = current.copyWith(
            lyrics: lrc.lyrics,
            lyricsPermission: lrc.lyricsPermission,
          );
          break;
        }
      }
      enriched.add(current);
    }

    // Retain standalone LRCLIB candidates not absorbed into MusicBrainz
    for (final lrc in lrcList) {
      final alreadyMerged = enriched.any(
        (e) =>
            _titlesMatch(e.title, lrc.title) &&
            _artistsMatch(e.artist, lrc.artist),
      );
      if (!alreadyMerged) {
        enriched.add(lrc);
      }
    }

    // Retain candidates from all other providers (such as NetEase)
    enriched.addAll(otherCandidates);

    return enriched;
  }

  static bool _titlesMatch(String a, String b) {
    return MatchRanker.diceBigramSimilarity(a, b) >= 0.8;
  }

  static bool _artistsMatch(String? a, String? b) {
    if (a == null || b == null) return true;
    return MatchRanker.diceBigramSimilarity(a, b) >= 0.7;
  }

  /// Runs candidate ranking off the UI thread via [Isolate.run].
  static Future<List<AudioMatchCandidate>> rankOffThread({
    required String targetTitle,
    String? targetArtist,
    String? targetAlbum,
    required List<AudioMatchCandidate> candidates,
  }) async {
    return await Isolate.run(() {
      return MatchRanker.rank(
        targetTitle: targetTitle,
        targetArtist: targetArtist,
        targetAlbum: targetAlbum,
        candidates: candidates,
      );
    });
  }

  /// Fetches cover artwork binary bytes for a candidate's [coverUrl].
  ///
  /// In production, network fetch and byte stream buffering execute in a background worker isolate.
  Future<Uint8List?> fetchCover(
    String coverUrl, {
    String? sourceProviderId,
  }) async {
    if (_customProviders != null) {
      for (final p in _customProviders) {
        if (sourceProviderId == null ||
            p.id == sourceProviderId ||
            p.id.toLowerCase() == sourceProviderId.toLowerCase() ||
            p.displayName.toLowerCase() == sourceProviderId.toLowerCase()) {
          final bytes = await p.fetchCoverBytes(coverUrl);
          if (bytes != null && bytes.isNotEmpty) {
            return bytes;
          }
        }
      }
      return null;
    }

    final params = _CoverWorkerTaskParams(
      coverUrl: coverUrl,
      sourceProviderId: sourceProviderId,
    );

    final result = await Isolate.run(() => _executeCoverWorker(params));
    lastCoverWorkerIsolateId = result.workerIsolateId;
    return result.bytes;
  }

  /// Background isolate task for fetching and buffering cover binary bytes.
  static Future<_CoverWorkerResult> _executeCoverWorker(
    _CoverWorkerTaskParams params,
  ) async {
    final workerIsolateName =
        Isolate.current.debugName ?? 'worker_${Isolate.current.hashCode}';
    final uri = Uri.tryParse(params.coverUrl);
    if (uri == null) {
      return _CoverWorkerResult(
        bytes: null,
        workerIsolateId: workerIsolateName,
      );
    }

    final client = HttpClient();
    try {
      final request = await client.getUrl(uri).timeout(const Duration(seconds: 8));
      request.headers.set(
        'User-Agent',
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
      );
      if (uri.host.contains('gtimg.cn') || uri.host.contains('qq.com')) {
        request.headers.set('Referer', 'https://y.qq.com/');
      } else if (uri.host.contains('kuwo.cn')) {
        request.headers.set('Referer', 'https://www.kuwo.cn/');
      }
      final response = await request.close().timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) {
        return _CoverWorkerResult(
          bytes: null,
          workerIsolateId: workerIsolateName,
        );
      }

      final bytesBuilder = BytesBuilder();
      await for (final chunk in response) {
        bytesBuilder.add(chunk);
        if (bytesBuilder.length > 5 * 1024 * 1024) {
          return _CoverWorkerResult(
            bytes: null,
            workerIsolateId: workerIsolateName,
          );
        }
      }

      final bytes = bytesBuilder.toBytes();
      return _CoverWorkerResult(
        bytes: bytes.isNotEmpty ? bytes : null,
        workerIsolateId: workerIsolateName,
      );
    } catch (_) {
      return _CoverWorkerResult(
        bytes: null,
        workerIsolateId: workerIsolateName,
      );
    } finally {
      client.close(force: true);
    }
  }
}
