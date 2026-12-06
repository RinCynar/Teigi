import 'dart:typed_data';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:teigi/shared/widgets/morphing_loading_indicator.dart';
import 'package:teigi/core/audio_tags/audio_metadata.dart';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/audio_tag_matcher.dart';
import 'package:teigi/core/audio_tags/match/filename_parser.dart';
import 'package:teigi/core/audio_tags/match/lyrics_conversion.dart';
import 'package:teigi/i18n/strings.dart';
import 'package:teigi/theme/tokens.dart';

/// Result returned when user explicitly confirms applying a candidate match to draft(s).
class AudioMatchResult {
  final AudioMatchCandidate candidate;
  final MatchFieldSelection selection;
  final Uint8List? coverBytes;
  final bool applyToAll;

  const AudioMatchResult({
    required this.candidate,
    required this.selection,
    this.coverBytes,
    required this.applyToAll,
  });
}

/// Dedicated responsive search results surface for online audio metadata, cover art, and lyrics.
class AudioMatchDialog extends StatefulWidget {
  final AudioMetadata currentMetadata;
  final String fileName;
  final int totalTracksCount;
  final AudioTagMatcher? matcher;

  const AudioMatchDialog({
    super.key,
    required this.currentMetadata,
    required this.fileName,
    this.totalTracksCount = 1,
    this.matcher,
  });

  /// Displays the search results dialog modally.
  static Future<AudioMatchResult?> show(
    BuildContext context, {
    required AudioMetadata currentMetadata,
    required String fileName,
    int totalTracksCount = 1,
    AudioTagMatcher? matcher,
  }) {
    return showDialog<AudioMatchResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AudioMatchDialog(
        currentMetadata: currentMetadata,
        fileName: fileName,
        totalTracksCount: totalTracksCount,
        matcher: matcher,
      ),
    );
  }

  @override
  State<AudioMatchDialog> createState() => _AudioMatchDialogState();
}

class _AudioMatchDialogState extends State<AudioMatchDialog> {
  late final AudioTagMatcher _matcher;
  late final TextEditingController _searchController;

  bool _isLoading = false;
  bool _hasSearched = false;
  String? _errorMessage;
  List<AudioMatchCandidate> _candidates = [];
  AudioMatchCandidate? _selectedCandidate;
  Uint8List? _previewCoverBytes;
  bool _isLoadingCover = false;
  String? _selectedSource;
  final ScrollController _sourceScrollController = ScrollController();
  double? _sourceWheelTarget;
  int _sourceWheelRevision = 0;

  late MatchFieldSelection _selection;
  bool _applyToAll = false;
  bool _includeBilingualLyrics = false;
  BilingualLayout _bilingualLayout = BilingualLayout.interleaved;
  LyricsFormat _lyricsFormat = LyricsFormat.line;
  ChineseScript _chineseScript = ChineseScript.original;
  String _formattedLyrics = '';
  bool _isFormattingLyrics = false;
  int _lyricsRevision = 0;
  int _mobileTabIndex = 0; // 0: Candidates, 1: Inspect & Select

  List<String> get _returnedSources {
    final sources = <String>[];
    for (final c in _candidates) {
      final s = c.source.trim();
      if (s.isNotEmpty && !sources.contains(s)) {
        sources.add(s);
      }
    }
    return sources;
  }

  List<AudioMatchCandidate> get _displayedCandidates {
    if (_selectedSource == null) return _candidates;
    return _candidates.where((c) => c.source.trim() == _selectedSource).toList();
  }

  @override
  void initState() {
    super.initState();
    _matcher = widget.matcher ?? AudioTagMatcher();
    final initialQuery = FilenameParser.resolveQuery(
      fileName: widget.fileName,
      existingTitle: widget.currentMetadata.title,
      existingArtist: widget.currentMetadata.artist,
    );
    _searchController = TextEditingController(text: initialQuery);
    _selection = const MatchFieldSelection();

    // Auto-initiate first search
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _executeSearch(initialQuery);
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    _sourceScrollController.dispose();
    super.dispose();
  }

  void _onSourcePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (!_sourceScrollController.hasClients) return;
      final position = _sourceScrollController.position;
      final target =
          (_sourceWheelTarget ?? position.pixels) + event.scrollDelta.dy;
      _sourceWheelTarget = target.clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      final revision = ++_sourceWheelRevision;
      _sourceScrollController.animateTo(
        _sourceWheelTarget!,
        duration: const Duration(milliseconds: 90),
        curve: Curves.linear,
      ).whenComplete(() {
        if (revision == _sourceWheelRevision) _sourceWheelTarget = null;
      });
    });
  }

  Future<void> _executeSearch(String query) async {
    final q = query.trim();
    if (q.isEmpty) return;

    setState(() {
      _isLoading = true;
      _hasSearched = true;
      _errorMessage = null;
      _candidates = [];
      _selectedCandidate = null;
      _previewCoverBytes = null;
      _selectedSource = null;
    });

    try {
      final results = await _matcher.search(
        query: q,
        title: widget.currentMetadata.title,
        artist: widget.currentMetadata.artist,
        album: widget.currentMetadata.album,
      );

      if (!mounted) return;

      setState(() {
        _isLoading = false;
        _candidates = results;
        _selectedSource = null;
        if (results.isNotEmpty) {
          _selectedCandidate = results.first;
          _selection = MatchFieldSelection(
            applyTitle: true,
            applyArtist: true,
            applyAlbum: true,
            applyAlbumArtist: true,
            applyYear: true,
            applyTrackNumber: true,
            applyCover: results.first.hasCover,
            applyLyrics: results.first.hasLyrics,
          );
        }
      });

      if (results.isNotEmpty && results.first.hasCover) {
        _loadCoverForCandidate(results.first);
      }
      if (results.isNotEmpty) _refreshLyrics(results.first);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = e.toString();
      });
    }
  }

  Future<void> _loadCoverForCandidate(AudioMatchCandidate candidate) async {
    if (!candidate.hasCover) {
      setState(() {
        _previewCoverBytes = null;
        _isLoadingCover = false;
      });
      return;
    }

    setState(() => _isLoadingCover = true);
    final bytes = await _matcher.fetchCover(
      candidate.coverUrl!,
      sourceProviderId: candidate.source,
    );
    if (!mounted) return;

    setState(() {
      _previewCoverBytes = bytes;
      _isLoadingCover = false;
    });
  }

  void _onSelectSource(String? source) {
    setState(() {
      _selectedSource = source;
      final displayed = _displayedCandidates;
      if (_selectedCandidate == null ||
          !displayed.any((c) => c.id == _selectedCandidate!.id)) {
        if (displayed.isNotEmpty) {
          final first = displayed.first;
          _selectedCandidate = first;
          _selection = MatchFieldSelection(
            applyTitle: true,
            applyArtist: true,
            applyAlbum: true,
            applyAlbumArtist: true,
            applyYear: true,
            applyTrackNumber: true,
            applyCover: first.hasCover,
            applyLyrics: first.hasLyrics,
          );
        }
      }
    });

    if (_selectedCandidate != null && _selectedCandidate!.hasCover) {
      _loadCoverForCandidate(_selectedCandidate!);
    }
    if (_selectedCandidate != null) _refreshLyrics(_selectedCandidate!);
  }

  Widget _buildSourceFilterRow(L10n l10n, ColorScheme scheme) {
    final sources = _returnedSources;
    if (sources.isEmpty) return const SizedBox.shrink();

    return Listener(
      onPointerSignal: _onSourcePointerSignal,
      child: ScrollConfiguration(
        behavior: const _SourceChipScrollBehavior(),
        child: SingleChildScrollView(
          controller: _sourceScrollController,
          scrollDirection: Axis.horizontal,
          child: Row(
        children: [
          FilterChip(
            key: const ValueKey('filter_chip_all'),
            label: Text(l10n.filterAll),
            selected: _selectedSource == null,
            showCheckmark: false,
            elevation: 0,
            pressElevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: TeigiRadii.small,
            ),
            side: BorderSide(
              color: _selectedSource == null
                  ? scheme.borderHighlight
                  : scheme.borderSubtle,
            ),
            onSelected: (_) => _onSelectSource(null),
          ),
          for (final source in sources) ...[
            const SizedBox(width: 8),
            FilterChip(
              key: ValueKey('filter_chip_$source'),
              label: Text(source),
              selected: _selectedSource == source,
              showCheckmark: false,
              elevation: 0,
              pressElevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: TeigiRadii.small,
              ),
              side: BorderSide(
                color: _selectedSource == source
                    ? scheme.borderHighlight
                    : scheme.borderSubtle,
              ),
              onSelected: (selected) {
                _onSelectSource(selected ? source : null);
              },
            ),
          ],
        ],
          ),
        ),
      ),
    );
  }

  void _onSelectCandidate(AudioMatchCandidate candidate) {
    setState(() {
      _selectedCandidate = candidate;
      _selection = MatchFieldSelection(
        applyTitle: true,
        applyArtist: true,
        applyAlbum: true,
        applyAlbumArtist: true,
        applyYear: true,
        applyTrackNumber: true,
        applyCover: candidate.hasCover,
        applyLyrics: candidate.hasLyrics,
      );
      _mobileTabIndex = 1; // On mobile, automatically jump to inspection pane
    });
    _loadCoverForCandidate(candidate);
    _refreshLyrics(candidate);
  }

  Future<void> _refreshLyrics(AudioMatchCandidate candidate) async {
    final revision = ++_lyricsRevision;
    if (mounted) setState(() => _isFormattingLyrics = true);
    String converted;
    try {
      converted = await LyricsConversion.formatAndConvert(
        lineLyrics: candidate.lyrics,
        wordLyrics: candidate.wordLyrics,
        ttmlLyrics: candidate.ttmlLyrics,
        translation: candidate.translatedLyrics,
        romanization: candidate.romanizedLyrics,
        format: _lyricsFormat,
        includeBilingual: _includeBilingualLyrics,
        layout: _bilingualLayout,
        script: _chineseScript,
      );
    } catch (_) {
      converted = candidate.lyrics ?? '';
    }
    if (!mounted ||
        revision != _lyricsRevision ||
        _selectedCandidate?.id != candidate.id) {
      return;
    }
    setState(() {
      _formattedLyrics = converted;
      _isFormattingLyrics = false;
    });
  }

  void _updateLyricsOptions({
    bool? bilingual,
    BilingualLayout? layout,
    LyricsFormat? format,
    ChineseScript? script,
  }) {
    final candidate = _selectedCandidate;
    setState(() {
      _includeBilingualLyrics = bilingual ?? _includeBilingualLyrics;
      _bilingualLayout = layout ?? _bilingualLayout;
      _lyricsFormat = format ?? _lyricsFormat;
      _chineseScript = script ?? _chineseScript;
    });
    if (candidate != null) _refreshLyrics(candidate);
  }

  void _confirmApply() {
    if (_selectedCandidate == null) return;
    Navigator.of(context).pop(
      AudioMatchResult(
        candidate: _selectedCandidate!.copyWith(lyrics: _formattedLyrics),
        selection: _selection,
        coverBytes: _previewCoverBytes,
        applyToAll: _applyToAll,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = L10n.resolveLanguage(
      Localizations.localeOf(context).languageCode,
    );
    final l10nStrings = L10n(l10n);
    final width = MediaQuery.sizeOf(context).width;
    final isDesktop = width >= 680;

    return Dialog(
      backgroundColor: scheme.surfaceContainerHigh,
      insetPadding: EdgeInsets.symmetric(
        horizontal: isDesktop ? 32 : 12,
        vertical: isDesktop ? 24 : 12,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: TeigiRadii.dialog,
        side: BorderSide(color: scheme.borderSubtle, width: 1),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 1040,
          maxHeight: MediaQuery.sizeOf(context).height * 0.92,
        ),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(l10nStrings, scheme),
              const SizedBox(height: 12),
              _buildSearchBar(l10nStrings, scheme),
              const SizedBox(height: 16),
              Expanded(
                child: isDesktop
                    ? _buildDesktopBody(l10nStrings, scheme)
                    : _buildMobileBody(l10nStrings, scheme),
              ),
              const SizedBox(height: 12),
              _buildDraftNotice(l10nStrings, scheme),
              const SizedBox(height: 12),
              _buildActionFooter(l10nStrings, scheme),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(L10n l10n, ColorScheme scheme) {
    return Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: scheme.secondaryContainer,
            borderRadius: TeigiRadii.medium,
          ),
          child: Icon(
            Icons.music_note_rounded,
            color: scheme.onSecondaryContainer,
            size: 20,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.matchOnlineTitle,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                widget.fileName,
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        IconButton(
          icon: const Icon(Icons.close_rounded),
          onPressed: () => Navigator.of(context).pop(),
          tooltip: l10n.cancelAction,
        ),
      ],
    );
  }

  Widget _buildSearchBar(L10n l10n, ColorScheme scheme) {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _searchController,
            decoration: InputDecoration(
              isDense: true,
              hintText: l10n.searchRefinement,
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              suffixIcon: _searchController.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear_rounded, size: 18),
                      onPressed: () {
                        _searchController.clear();
                        setState(() {});
                      },
                    )
                  : null,
              filled: true,
              fillColor: scheme.surfaceContainerLow,
              border: OutlineInputBorder(
                borderRadius: TeigiRadii.medium,
                borderSide: BorderSide(
                  color: scheme.borderSubtle,
                ),
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 10,
              ),
            ),
            onSubmitted: _executeSearch,
          ),
        ),
        const SizedBox(width: 10),
        FilledButton.icon(
          onPressed: _isLoading
              ? null
              : () => _executeSearch(_searchController.text),
          icon: _isLoading
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: MorphingLoadingIndicator(size: 16),
                )
              : const Icon(Icons.search_rounded, size: 18),
          label: Text(l10n.searchAction),
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            shape: RoundedRectangleBorder(
              borderRadius: TeigiRadii.medium,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDesktopBody(L10n l10n, ColorScheme scheme) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Left candidate list
        Expanded(flex: 4, child: _buildCandidateListPane(l10n, scheme)),
        const SizedBox(width: 16),
        // Right comparison and inspector
        Expanded(flex: 5, child: _buildInspectorPane(l10n, scheme)),
      ],
    );
  }

  Widget _buildMobileBody(L10n l10n, ColorScheme scheme) {
    final useCompactTabs = MediaQuery.sizeOf(context).width < 440;
    return Column(
      children: [
        SegmentedButton<int>(
          segments: [
            ButtonSegment(
              value: 0,
              label: Text(
                '${l10n.candidateListTitle} (${_displayedCandidates.length})',
              ),
              icon: useCompactTabs
                  ? null
                  : const Icon(Icons.format_list_bulleted_rounded, size: 16),
            ),
            ButtonSegment(
              value: 1,
              label: Text(l10n.inspectAndCompare),
              icon: useCompactTabs
                  ? null
                  : const Icon(Icons.compare_arrows_rounded, size: 16),
            ),
          ],
          selected: {_mobileTabIndex},
          showSelectedIcon: false,
          style: SegmentedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 4),
          ),
          onSelectionChanged: (set) {
            setState(() => _mobileTabIndex = set.first);
          },
        ),
        const SizedBox(height: 12),
        Expanded(
          child: _mobileTabIndex == 0
              ? _buildCandidateListPane(l10n, scheme)
              : _buildInspectorPane(l10n, scheme),
        ),
      ],
    );
  }

  Widget _buildCandidateListPane(L10n l10n, ColorScheme scheme) {
    if (_isLoading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const MorphingLoadingIndicator(),
            const SizedBox(height: 16),
            Text(
              l10n.searchingStatus,
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      );
    }

    if (_errorMessage != null) {
      return Center(
        child: Card(
          color: scheme.errorContainer,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: TeigiRadii.card,
            side: BorderSide(color: scheme.borderSubtle, width: 1),
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.cloud_off_rounded, color: scheme.error, size: 36),
                const SizedBox(height: 12),
                Text(
                  l10n.matchNetworkError,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: scheme.onErrorContainer,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.tonalIcon(
                  onPressed: () => _executeSearch(_searchController.text),
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: Text(l10n.retryAction),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (_hasSearched && _candidates.isEmpty) {
      return Center(
        child: Card(
          color: scheme.surfaceContainerLow,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: TeigiRadii.card,
            side: BorderSide(color: scheme.borderSubtle, width: 1),
          ),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.search_off_rounded,
                  size: 40,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(height: 12),
                Text(
                  l10n.noMatchesFound,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final displayedCandidates = _displayedCandidates;
    final sources = _returnedSources;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (sources.isNotEmpty) ...[
          _buildSourceFilterRow(l10n, scheme),
          const SizedBox(height: 8),
        ],
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLowest,
              borderRadius: TeigiRadii.card,
              border: Border.all(
                color: scheme.borderSubtle,
              ),
            ),
            child: ListView.separated(
              padding: const EdgeInsets.all(8),
              itemCount: displayedCandidates.length,
              separatorBuilder: (_, _) => const SizedBox(height: 6),
              itemBuilder: (context, index) {
                final candidate = displayedCandidates[index];
                final isSelected = _selectedCandidate?.id == candidate.id;

          return Card(
            elevation: 0,
            color: isSelected
                ? scheme.secondaryContainer
                : scheme.surfaceContainerLow,
            shape: RoundedRectangleBorder(
              borderRadius: TeigiRadii.card,
              side: BorderSide(
                color: isSelected
                    ? scheme.borderHighlight
                    : scheme.borderSubtle,
                width: 1,
              ),
            ),
            child: InkWell(
              borderRadius: TeigiRadii.card,
              onTap: () => _onSelectCandidate(candidate),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        // Score chip
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: _getScoreColor(
                              candidate.confidence,
                              scheme,
                            ).withValues(alpha: 0.15),
                            borderRadius: TeigiRadii.small,
                          ),
                          child: Text(
                            '${(candidate.score * 100).toInt()}% Match',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: _getScoreColor(
                                candidate.confidence,
                                scheme,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        // Source provider badge
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerHighest,
                              borderRadius: TeigiRadii.small,
                            ),
                            child: Text(
                              candidate.source,
                              style: TextStyle(
                                fontSize: 10,
                                color: scheme.onSurfaceVariant,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        const Spacer(),
                        if (candidate.hasLyrics)
                          Icon(
                            Icons.lyrics_rounded,
                            size: 14,
                            color: scheme.primary,
                          ),
                        if (candidate.hasCover) ...[
                          const SizedBox(width: 4),
                          Icon(
                            Icons.image_rounded,
                            size: 14,
                            color: scheme.secondary,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      candidate.title,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (candidate.artist != null)
                      Text(
                        candidate.artist!,
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    if (candidate.album != null)
                      Text(
                        candidate.album!,
                        style: TextStyle(
                          fontSize: 11,
                          color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    const SizedBox(height: 6),
                    // Eligibility indicator pills
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        _buildPermissionPill(
                          label: candidate.hasCover
                              ? 'Cover: Available'
                              : 'No Cover',
                          isEligible: candidate.hasCover,
                          scheme: scheme,
                        ),
                        _buildPermissionPill(
                          label: candidate.hasLyrics
                              ? 'Lyrics: Available'
                              : 'No Lyrics',
                          isEligible: candidate.hasLyrics,
                          scheme: scheme,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ),
  ),
],
);
  }

  Widget _buildPermissionPill({
    required String label,
    required bool isEligible,
    required ColorScheme scheme,
  }) {
    final fill = isEligible
        ? scheme.secondaryContainer
        : scheme.tertiaryContainer;
    final onFill = isEligible
        ? scheme.onSecondaryContainer
        : scheme.onTertiaryContainer;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: TeigiRadii.small,
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w600,
          color: onFill,
        ),
      ),
    );
  }

  Color _getScoreColor(MatchConfidence conf, ColorScheme scheme) {
    switch (conf) {
      case MatchConfidence.high:
        return scheme.primary;
      case MatchConfidence.medium:
        return scheme.secondary;
      case MatchConfidence.low:
        return scheme.tertiary;
    }
  }

  Widget _buildInspectorPane(L10n l10n, ColorScheme scheme) {
    final candidate = _selectedCandidate;
    if (candidate == null) {
      return Center(
        child: Text(
          'Select a candidate to inspect tags',
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        borderRadius: TeigiRadii.card,
        border: Border.all(
          color: scheme.borderSubtle,
        ),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Comparison title
            Text(
              l10n.inspectAndCompare,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),

            // Tag field comparison table
            _buildComparisonCard(candidate, l10n, scheme),
            const SizedBox(height: 14),

            // Cover Preview & Rights Card
            _buildCoverPreviewCard(candidate, l10n, scheme),
            const SizedBox(height: 14),

            // Lyrics Preview & Rights Card
            _buildLyricsPreviewCard(candidate, l10n, scheme),
            const SizedBox(height: 14),

            // Granular Field Selection Checkboxes
            _buildFieldSelectionCard(candidate, l10n, scheme),
            const SizedBox(height: 14),

            // Target Track Selection
            _buildTargetTrackCard(l10n, scheme),
          ],
        ),
      ),
    );
  }

  Widget _buildComparisonCard(
    AudioMatchCandidate c,
    L10n l10n,
    ColorScheme scheme,
  ) {
    return Card(
      color: scheme.surfaceContainerLow,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: TeigiRadii.card,
        side: BorderSide(color: scheme.borderSubtle, width: 1),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            _buildComparisonRow(
              'Title',
              widget.currentMetadata.title,
              c.title,
              scheme,
            ),
            const Divider(height: 12),
            _buildComparisonRow(
              'Artist',
              widget.currentMetadata.artist,
              c.artist,
              scheme,
            ),
            const Divider(height: 12),
            _buildComparisonRow(
              'Album',
              widget.currentMetadata.album,
              c.album,
              scheme,
            ),
            const Divider(height: 12),
            _buildComparisonRow(
              'Year',
              widget.currentMetadata.year,
              c.year,
              scheme,
            ),
            const Divider(height: 12),
            _buildComparisonRow(
              'Track #',
              widget.currentMetadata.trackNumber,
              c.trackNumber,
              scheme,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildComparisonRow(
    String label,
    String? current,
    String? candidate,
    ColorScheme scheme,
  ) {
    final hasDiff =
        (current ?? '') != (candidate ?? '') &&
        (candidate != null && candidate.isNotEmpty);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 60,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                current ?? '—',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        Icon(Icons.arrow_forward_rounded, size: 14, color: scheme.onSurfaceVariant),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            candidate ?? '—',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: hasDiff ? scheme.primary : scheme.onSurface,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _buildCoverPreviewCard(
    AudioMatchCandidate c,
    L10n l10n,
    ColorScheme scheme,
  ) {
    final isEligible = c.coverPermission.isEligible;

    return Card(
      color: scheme.surfaceContainerLow,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: TeigiRadii.card,
        side: BorderSide(color: scheme.borderSubtle, width: 1),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.image_rounded, size: 18, color: scheme.primary),
                const SizedBox(width: 8),
                Text(
                  l10n.coverPreviewLabel,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const Spacer(),
                _buildPermissionPill(
                  label: isEligible
                      ? l10n.eligibleForEmbedding
                      : l10n.previewOnlyIneligible,
                  isEligible: isEligible,
                  scheme: scheme,
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: TeigiRadii.small,
                    border: Border.all(
                      color: scheme.borderSubtle,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: _isLoadingCover
                      ? const Center(
                          child: SizedBox(
                            width: 20,
                            height: 20,
                            child: MorphingLoadingIndicator(size: 16),
                          ),
                        )
                      : _previewCoverBytes != null
                      ? Image.memory(_previewCoverBytes!, fit: BoxFit.cover)
                      : Center(
                          child: Icon(
                            Icons.music_note,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'License: ${c.coverPermission.license}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (c.coverPermission.attribution != null)
                        Text(
                          'Attribution: ${c.coverPermission.attribution}',
                          style: TextStyle(
                            fontSize: 10,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      const SizedBox(height: 4),
                      Text(
                        isEligible
                            ? c.coverPermission.obligations
                            : (c.coverPermission.ineligibilityReason ??
                                  l10n.coverIneligibleNotice),
                        style: TextStyle(
                          fontSize: 10,
                          color: isEligible ? scheme.primary : scheme.error,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLyricsPreviewCard(
    AudioMatchCandidate c,
    L10n l10n,
    ColorScheme scheme,
  ) {
    final isEligible = c.lyricsPermission.isEligible;

    return Card(
      color: scheme.surfaceContainerLow,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: TeigiRadii.card,
        side: BorderSide(color: scheme.borderSubtle, width: 1),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.lyrics_rounded, size: 18, color: scheme.primary),
                const SizedBox(width: 8),
                Text(
                  l10n.lyricsPreviewLabel,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const Spacer(),
                _buildPermissionPill(
                  label: isEligible
                      ? l10n.eligibleForEmbedding
                      : l10n.previewOnlyIneligible,
                  isEligible: isEligible,
                  scheme: scheme,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'License: ${c.lyricsPermission.license}',
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
            ),
            if (c.lyricsPermission.attribution != null)
              Text(
                'Attribution: ${c.lyricsPermission.attribution}',
                style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant),
              ),
            const SizedBox(height: 4),
            Text(
              isEligible
                  ? c.lyricsPermission.obligations
                  : (c.lyricsPermission.ineligibilityReason ??
                        l10n.lyricsIneligibleNotice),
              style: TextStyle(
                fontSize: 10,
                color: isEligible ? scheme.primary : scheme.error,
              ),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<LyricsFormat>(
              initialValue: _lyricsFormat,
              decoration: InputDecoration(
                labelText: l10n.lyricsFormat,
                isDense: true,
              ),
              items: [
                DropdownMenuItem(
                  value: LyricsFormat.line,
                  child: Text(l10n.lineLyrics),
                ),
                DropdownMenuItem(
                  value: LyricsFormat.word,
                  child: Text(l10n.wordLyrics),
                ),
                DropdownMenuItem(
                  value: LyricsFormat.ttml,
                  child: Text(l10n.ttmlLyrics),
                ),
              ],
              onChanged: (value) => _updateLyricsOptions(format: value),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(l10n.bilingualLyrics),
              value: _includeBilingualLyrics,
              onChanged: (value) => _updateLyricsOptions(bilingual: value),
            ),
            if (_includeBilingualLyrics)
              DropdownButtonFormField<BilingualLayout>(
                initialValue: _bilingualLayout,
                decoration: InputDecoration(
                  labelText: l10n.bilingualLayout,
                  isDense: true,
                ),
                items: [
                  DropdownMenuItem(
                    value: BilingualLayout.interleaved,
                    child: Text(l10n.interleavedLayout),
                  ),
                  DropdownMenuItem(
                    value: BilingualLayout.merged,
                    child: Text(l10n.mergedLayout),
                  ),
                ],
                onChanged: (value) => _updateLyricsOptions(layout: value),
              ),
            DropdownButtonFormField<ChineseScript>(
              initialValue: _chineseScript,
              decoration: InputDecoration(
                labelText: l10n.chineseScript,
                isDense: true,
              ),
              items: [
                DropdownMenuItem(
                  value: ChineseScript.original,
                  child: Text(l10n.originalScript),
                ),
                DropdownMenuItem(
                  value: ChineseScript.simplified,
                  child: Text(l10n.simplifiedScript),
                ),
                DropdownMenuItem(
                  value: ChineseScript.traditional,
                  child: Text(l10n.traditionalScript),
                ),
              ],
              onChanged: (value) => _updateLyricsOptions(script: value),
            ),
            const SizedBox(height: 8),
            Container(
              height: 100,
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: TeigiRadii.small,
              ),
              child: c.hasLyrics
                  ? SingleChildScrollView(
                      child: Text(
                        _formattedLyrics.isNotEmpty
                            ? _formattedLyrics
                            : c.lyrics ?? '',
                        style: const TextStyle(
                          fontSize: 11,
                          fontFamily: 'monospace',
                        ),
                      ),
                    )
                  : Center(
                      child: Text(
                        l10n.noLyricsAvailable,
                        style: TextStyle(
                          fontSize: 11,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFieldSelectionCard(
    AudioMatchCandidate c,
    L10n l10n,
    ColorScheme scheme,
  ) {
    final canCover = _selection.canApplyCover(c);
    final canLyrics = _selection.canApplyLyrics(c);

    return Card(
      color: scheme.surfaceContainerLow,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: TeigiRadii.card,
        side: BorderSide(color: scheme.borderSubtle, width: 1),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  'Fields to Apply',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                  ),
                  onPressed: () {
                    setState(() {
                      _selection = _selection.copyWith(
                        applyTitle: true,
                        applyArtist: true,
                        applyAlbum: true,
                        applyAlbumArtist: true,
                        applyYear: true,
                        applyTrackNumber: true,
                        applyCover: canCover,
                        applyLyrics: canLyrics,
                      );
                    });
                  },
                  child: Text(
                    l10n.selectAllFields,
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                  ),
                  onPressed: () {
                    setState(() {
                      _selection = const MatchFieldSelection(
                        applyTitle: false,
                        applyArtist: false,
                        applyAlbum: false,
                        applyAlbumArtist: false,
                        applyYear: false,
                        applyTrackNumber: false,
                        applyCover: false,
                        applyLyrics: false,
                      );
                    });
                  },
                  child: Text(
                    l10n.deselectAllFields,
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
              ],
            ),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                _buildFieldCheckbox('Title', _selection.applyTitle, (v) {
                  setState(
                    () => _selection = _selection.copyWith(applyTitle: v),
                  );
                }),
                _buildFieldCheckbox('Artist', _selection.applyArtist, (v) {
                  setState(
                    () => _selection = _selection.copyWith(applyArtist: v),
                  );
                }),
                _buildFieldCheckbox('Album', _selection.applyAlbum, (v) {
                  setState(
                    () => _selection = _selection.copyWith(applyAlbum: v),
                  );
                }),
                _buildFieldCheckbox(
                  'Album Artist',
                  _selection.applyAlbumArtist,
                  (v) {
                    setState(
                      () =>
                          _selection = _selection.copyWith(applyAlbumArtist: v),
                    );
                  },
                ),
                _buildFieldCheckbox('Year', _selection.applyYear, (v) {
                  setState(
                    () => _selection = _selection.copyWith(applyYear: v),
                  );
                }),
                _buildFieldCheckbox('Track #', _selection.applyTrackNumber, (
                  v,
                ) {
                  setState(
                    () => _selection = _selection.copyWith(applyTrackNumber: v),
                  );
                }),
                // Cover art checkbox (enabled when candidate has cover)
                _buildFieldCheckbox(
                  'Cover Art',
                  _selection.applyCover,
                  canCover
                      ? (v) => setState(
                          () => _selection = _selection.copyWith(applyCover: v),
                        )
                      : null,
                  disabledTooltip: 'No cover art available for this candidate',
                ),
                // Lyrics checkbox (enabled when candidate has lyrics)
                _buildFieldCheckbox(
                  'Lyrics',
                  _selection.applyLyrics,
                  canLyrics
                      ? (v) => setState(
                          () =>
                              _selection = _selection.copyWith(applyLyrics: v),
                        )
                      : null,
                  disabledTooltip: 'No lyrics available for this candidate',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFieldCheckbox(
    String label,
    bool value,
    ValueChanged<bool?>? onChanged, {
    String? disabledTooltip,
  }) {
    final widget = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Checkbox(
          value: value,
          onChanged: onChanged,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
        ),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: onChanged == null ? Theme.of(context).colorScheme.onSurfaceVariant : null,
          ),
        ),
      ],
    );

    if (disabledTooltip != null && onChanged == null) {
      return Tooltip(message: disabledTooltip, child: widget);
    }
    return widget;
  }

  Widget _buildTargetTrackCard(L10n l10n, ColorScheme scheme) {
    return Card(
      color: scheme.surfaceContainerLow,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: TeigiRadii.card,
        side: BorderSide(color: scheme.borderSubtle, width: 1),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Target Tracks',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
            ),
            InkWell(
              onTap: () => setState(() => _applyToAll = false),
              borderRadius: TeigiRadii.medium,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    RadioGroup<bool>(
                      groupValue: _applyToAll,
                      onChanged: (value) =>
                          setState(() => _applyToAll = value ?? false),
                      child: const Radio<bool>(
                        value: false,
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.applyToCurrentTrack,
                            style: const TextStyle(fontSize: 12),
                          ),
                          Text(
                            widget.fileName,
                            style: TextStyle(
                              fontSize: 11,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (widget.totalTracksCount > 1)
              InkWell(
                onTap: () => setState(() => _applyToAll = true),
                borderRadius: TeigiRadii.medium,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      RadioGroup<bool>(
                        groupValue: _applyToAll,
                        onChanged: (value) =>
                            setState(() => _applyToAll = value ?? false),
                        child: const Radio<bool>(
                          value: true,
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${l10n.applyToAllTracks} (${widget.totalTracksCount})',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildDraftNotice(L10n l10n, ColorScheme scheme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: TeigiRadii.medium,
        border: Border.all(color: scheme.borderSubtle),
      ),
      child: Row(
        children: [
          Icon(
            Icons.info_outline_rounded,
            size: 16,
            color: scheme.onSecondaryContainer,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              l10n.draftNoticeBanner,
              style: TextStyle(
                fontSize: 11,
                color: scheme.onSecondaryContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionFooter(L10n l10n, ColorScheme scheme) {
    final cancelButton = OutlinedButton(
      onPressed: () => Navigator.of(context).pop(),
      child: Text(l10n.cancelAction),
    );
    final applyButton = FilledButton(
      onPressed: _selectedCandidate == null || _isFormattingLyrics
          ? null
          : _confirmApply,
      child: Text(l10n.applyToDraftAction),
    );

    if (MediaQuery.sizeOf(context).width < 440) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [cancelButton, const SizedBox(height: 8), applyButton],
      );
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [cancelButton, const SizedBox(width: 12), applyButton],
    );
  }
}

class _SourceChipScrollBehavior extends MaterialScrollBehavior {
  const _SourceChipScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
    ...super.dragDevices,
    PointerDeviceKind.mouse,
  };
}
