import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:teigi/core/audio_tags/match/audio_match_candidate.dart';
import 'package:teigi/core/audio_tags/match/audio_tag_matcher.dart';
import 'package:teigi/core/audio_tags/match/content_provenance.dart';
import 'package:teigi/core/audio_tags/match/filename_parser.dart';
import 'package:teigi/features/tools/audio_tag_editor/audio_tag_editor_view.dart';
import 'package:teigi/i18n/strings.dart';
import 'package:teigi/theme/tokens.dart';

/// Modal dialog for online metadata, cover art, and lyrics matching.
class AudioMatchDialog extends ConsumerStatefulWidget {
  final AudioTrackItem currentTrack;
  final List<AudioTrackItem> allTracks;
  final AudioTagMatcher? matcher;

  const AudioMatchDialog({
    super.key,
    required this.currentTrack,
    required this.allTracks,
    this.matcher,
  });

  @override
  ConsumerState<AudioMatchDialog> createState() => _AudioMatchDialogState();
}

class _AudioMatchDialogState extends ConsumerState<AudioMatchDialog> {
  late final AudioTagMatcher _matcher;
  late final TextEditingController _queryController;
  late final FocusNode _queryFocus;

  String _selectedSource = 'all';
  MatchFieldSelection _selection = const MatchFieldSelection();
  bool _applyToAll = false;

  bool _isSearching = false;
  String? _errorMessage;
  List<AudioMatchCandidate> _candidates = [];
  int _selectedIndex = 0;

  Uint8List? _previewCoverBytes;
  bool _isLoadingCover = false;

  @override
  void initState() {
    super.initState();
    _matcher = widget.matcher ?? AudioTagMatcher();
    final resolution = FilenameParser.resolveSearchQuery(
      metadata: widget.currentTrack.metadata,
      filename: widget.currentTrack.fileName,
    );
    _queryController = TextEditingController(text: resolution.query);
    _queryFocus = FocusNode();

    // Trigger initial search on open
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _executeSearch();
    });
  }

  @override
  void dispose() {
    _queryController.dispose();
    _queryFocus.dispose();
    super.dispose();
  }

  Future<void> _executeSearch() async {
    final queryText = _queryController.text.trim();
    if (queryText.isEmpty) return;

    setState(() {
      _isSearching = true;
      _errorMessage = null;
      _candidates = [];
      _selectedIndex = 0;
      _previewCoverBytes = null;
    });

    try {
      final results = await _matcher.search(
        query: queryText,
        providerId: _selectedSource,
      );

      if (!mounted) return;

      setState(() {
        _isSearching = false;
        _candidates = results;
        _selectedIndex = 0;
      });

      if (_candidates.isNotEmpty) {
        _loadCoverForCandidate(_candidates.first);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSearching = false;
        _errorMessage = e.toString();
      });
    }
  }

  Future<void> _loadCoverForCandidate(AudioMatchCandidate candidate) async {
    if (candidate.coverBytes != null && candidate.coverBytes!.isNotEmpty) {
      if (mounted) {
        setState(() => _previewCoverBytes = candidate.coverBytes);
      }
      return;
    }

    if (candidate.coverUrl == null || candidate.coverUrl!.isEmpty) {
      if (mounted) {
        setState(() => _previewCoverBytes = null);
      }
      return;
    }

    setState(() => _isLoadingCover = true);
    final bytes = await _matcher.fetchCover(
      candidate.coverUrl!,
      sourceProviderId: candidate.source,
    );

    if (mounted) {
      setState(() {
        _previewCoverBytes = bytes;
        _isLoadingCover = false;
      });
    }
  }

  void _onCandidateSelected(int index) {
    if (index < 0 || index >= _candidates.length) return;
    setState(() {
      _selectedIndex = index;
    });
    _loadCoverForCandidate(_candidates[index]);
  }

  void _applySelectedMatch() {
    if (_candidates.isEmpty || _selectedIndex >= _candidates.length) return;
    final candidate = _candidates[_selectedIndex];

    int updatedCount = 0;
    if (_applyToAll) {
      for (final track in widget.allTracks) {
        track.metadata = _selection.applyTo(
          track.metadata,
          candidate,
          resolvedCoverBytes: _previewCoverBytes,
        );
        updatedCount++;
      }
    } else {
      widget.currentTrack.metadata = _selection.applyTo(
        widget.currentTrack.metadata,
        candidate,
        resolvedCoverBytes: _previewCoverBytes,
      );
      updatedCount = 1;
    }

    Navigator.of(context).pop(updatedCount);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    final scheme = Theme.of(context).colorScheme;

    return Dialog(
      backgroundColor: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: TeigiRadii.card,
        side: BorderSide(color: scheme.borderSubtle, width: 1),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: 900,
          maxHeight: 700,
          minWidth: 320,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 650;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 1. Dialog Header & Search Bar
                _buildHeader(context, scheme, l10n),
                const Divider(height: 1),

                // 2. Main Content
                Expanded(
                  child: _isSearching
                      ? _buildSearchingState(scheme, l10n)
                      : (_errorMessage != null
                          ? _buildErrorState(scheme, l10n)
                          : (_candidates.isEmpty
                              ? _buildEmptyState(scheme, l10n)
                              : (isWide
                                  ? _buildWideContent(scheme, l10n)
                                  : _buildNarrowContent(scheme, l10n)))),
                ),

                const Divider(height: 1),
                // 3. Footer with Apply Options
                _buildFooter(scheme, l10n),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, ColorScheme scheme, L10n l10n) {
    return Padding(
      padding: const EdgeInsets.all(TeigiSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.travel_explore_rounded, color: scheme.primary, size: 22),
              const SizedBox(width: TeigiSpacing.sm),
              Expanded(
                child: Text(
                  l10n.searchMetadata,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: TeigiSpacing.sm),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _queryController,
                  focusNode: _queryFocus,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _executeSearch(),
                  decoration: InputDecoration(
                    hintText: l10n.searchQueryHint,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: TeigiSpacing.sm),
              FilledButton.icon(
                onPressed: _isSearching ? null : _executeSearch,
                icon: const Icon(Icons.search_rounded, size: 18),
                label: Text(l10n.search),
              ),
            ],
          ),
          const SizedBox(height: TeigiSpacing.xs),
          // Source filter chips
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _buildSourceFilterChip('all', l10n.sourceAll, scheme),
                const SizedBox(width: 6),
                _buildSourceFilterChip('musicbrainz', l10n.sourceMusicbrainz, scheme),
                const SizedBox(width: 6),
                _buildSourceFilterChip('lrclib', l10n.sourceLrclib, scheme),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSourceFilterChip(
      String sourceId, String label, ColorScheme scheme) {
    final isSelected = _selectedSource == sourceId;
    return ChoiceChip(
      label: Text(label, style: const TextStyle(fontSize: 12)),
      selected: isSelected,
      onSelected: (val) {
        if (val) {
          setState(() => _selectedSource = sourceId);
          _executeSearch();
        }
      },
    );
  }

  Widget _buildSearchingState(ColorScheme scheme, L10n l10n) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: TeigiSpacing.md),
          Text(
            l10n.searchingMetadata,
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState(ColorScheme scheme, L10n l10n) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(TeigiSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline_rounded, size: 40, color: scheme.error),
            const SizedBox(height: TeigiSpacing.sm),
            Text(
              l10n.searchFailed,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
            ),
            if (_errorMessage != null) ...[
              const SizedBox(height: TeigiSpacing.xs),
              Text(
                _errorMessage!,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ],
            const SizedBox(height: TeigiSpacing.md),
            FilledButton.tonalIcon(
              onPressed: _executeSearch,
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: Text(l10n.retry),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(ColorScheme scheme, L10n l10n) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(TeigiSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.music_off_rounded,
              size: 40,
              color: scheme.onSurfaceVariant.withValues(alpha: 0.5),
            ),
            const SizedBox(height: TeigiSpacing.sm),
            Text(
              l10n.noMatchesFound,
              style: TextStyle(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWideContent(ColorScheme scheme, L10n l10n) {
    final selectedCandidate =
        _candidates.isNotEmpty ? _candidates[_selectedIndex] : null;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Left Column: Candidate List
        Expanded(
          flex: 4,
          child: _buildCandidateList(scheme, l10n),
        ),
        const VerticalDivider(width: 1),

        // Right Column: Preview & Field Selection
        Expanded(
          flex: 5,
          child: selectedCandidate == null
              ? const SizedBox.shrink()
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(TeigiSpacing.md),
                  child: _buildCandidateDetails(
                      selectedCandidate, scheme, l10n),
                ),
        ),
      ],
    );
  }

  Widget _buildNarrowContent(ColorScheme scheme, L10n l10n) {
    final selectedCandidate =
        _candidates.isNotEmpty ? _candidates[_selectedIndex] : null;

    return ListView(
      padding: const EdgeInsets.all(TeigiSpacing.sm),
      children: [
        Text(
          l10n.matchResults,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: TeigiSpacing.xs),
        SizedBox(
          height: 180,
          child: _buildCandidateList(scheme, l10n),
        ),
        const SizedBox(height: TeigiSpacing.md),
        if (selectedCandidate != null) ...[
          const Divider(),
          _buildCandidateDetails(selectedCandidate, scheme, l10n),
        ],
      ],
    );
  }

  Widget _buildCandidateList(ColorScheme scheme, L10n l10n) {
    return ListView.separated(
      padding: const EdgeInsets.all(TeigiSpacing.xs),
      itemCount: _candidates.length,
      separatorBuilder: (_, _) => const SizedBox(height: 4),
      itemBuilder: (context, index) {
        final candidate = _candidates[index];
        final isSelected = index == _selectedIndex;

        return Material(
          color: isSelected
              ? scheme.primaryContainer.withValues(alpha: 0.35)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => _onCandidateSelected(index),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  _buildSourceBadge(candidate.sourceDisplayName, scheme),
                  const SizedBox(width: TeigiSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          candidate.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight:
                                isSelected ? FontWeight.bold : FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                        Text(
                          [
                            if (candidate.artist?.isNotEmpty == true)
                              candidate.artist!,
                            if (candidate.album?.isNotEmpty == true)
                              candidate.album!,
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: TeigiSpacing.xs),
                  _buildConfidenceBadge(candidate.confidence, l10n, scheme),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSourceBadge(String source, ColorScheme scheme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        source,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.bold,
          color: scheme.onSurfaceVariant,
        ),
      ),
    );
  }

  Widget _buildConfidenceBadge(
      MatchConfidence conf, L10n l10n, ColorScheme scheme) {
    Color bg;
    Color fg;
    String label;

    switch (conf) {
      case MatchConfidence.high:
        bg = scheme.primary.withValues(alpha: 0.15);
        fg = scheme.primary;
        label = l10n.matchConfidenceHigh;
        break;
      case MatchConfidence.medium:
        bg = scheme.secondary.withValues(alpha: 0.15);
        fg = scheme.secondary;
        label = l10n.matchConfidenceMedium;
        break;
      case MatchConfidence.low:
        bg = scheme.surfaceContainerHighest;
        fg = scheme.onSurfaceVariant;
        label = l10n.matchConfidenceLow;
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: fg),
      ),
    );
  }

  Widget _buildPermissionBadge({
    required ContentProvenance provenance,
    required ColorScheme scheme,
    required L10n l10n,
    bool compact = false,
  }) {
    final isEligible = provenance.isEligible;
    final bg = isEligible
        ? scheme.primary.withValues(alpha: 0.15)
        : scheme.error.withValues(alpha: 0.15);
    final fg = isEligible ? scheme.primary : scheme.error;
    final icon =
        isEligible ? Icons.verified_user_rounded : Icons.gpp_bad_rounded;
    final label =
        isEligible ? l10n.permissionEligible : l10n.permissionIneligible;

    return Tooltip(
      message: isEligible
          ? '${provenance.source} (${provenance.license})\n${provenance.attribution ?? ""}'
              .trim()
          : (provenance.ineligibilityReason ?? l10n.permissionIneligible),
      child: Container(
        constraints: compact ? const BoxConstraints(maxWidth: 80) : null,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: fg.withValues(alpha: 0.3), width: 0.8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: fg),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  color: fg,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCandidateDetails(
    AudioMatchCandidate candidate,
    ColorScheme scheme,
    L10n l10n,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. Cover & Main comparison
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Cover thumbnail with permission badge
            Column(
              children: [
                Container(
                  width: 80,
                  height: 80,
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: scheme.borderSubtle, width: 1),
                  ),
                  child: _isLoadingCover
                      ? const Center(
                          child: SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : (_previewCoverBytes != null
                          ? ClipRRect(
                              borderRadius: BorderRadius.circular(7),
                              child: Image.memory(
                                _previewCoverBytes!,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => Icon(
                                  Icons.album_rounded,
                                  size: 32,
                                  color: scheme.onSurfaceVariant
                                      .withValues(alpha: 0.5),
                                ),
                              ),
                            )
                          : Icon(
                              Icons.album_rounded,
                              size: 32,
                              color: scheme.onSurfaceVariant
                                  .withValues(alpha: 0.5),
                            )),
                ),
                if (candidate.hasCover) ...[
                  const SizedBox(height: 4),
                  _buildPermissionBadge(
                    provenance: candidate.coverPermission,
                    scheme: scheme,
                    l10n: l10n,
                    compact: true,
                  ),
                ],
              ],
            ),
            const SizedBox(width: TeigiSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    candidate.title,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                  ),
                  if (candidate.artist?.isNotEmpty == true)
                    Text(
                      candidate.artist!,
                      style: TextStyle(
                        fontSize: 13,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  if (candidate.album?.isNotEmpty == true)
                    Text(
                      candidate.album!,
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  if (candidate.year?.isNotEmpty == true)
                    Text(
                      candidate.year!,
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
        const SizedBox(height: TeigiSpacing.md),

        // 2. Field Selection Checkboxes
        Text(
          l10n.applyFields,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            _buildFieldCheckbox(
              label: l10n.tagTitle,
              value: _selection.applyTitle,
              hasData: candidate.title.isNotEmpty,
              onChanged: (v) => setState(
                  () => _selection = _selection.copyWith(applyTitle: v)),
              l10n: l10n,
            ),
            _buildFieldCheckbox(
              label: l10n.tagArtist,
              value: _selection.applyArtist,
              hasData: candidate.artist?.isNotEmpty == true,
              onChanged: (v) => setState(
                  () => _selection = _selection.copyWith(applyArtist: v)),
              l10n: l10n,
            ),
            _buildFieldCheckbox(
              label: l10n.tagAlbum,
              value: _selection.applyAlbum,
              hasData: candidate.album?.isNotEmpty == true,
              onChanged: (v) => setState(
                  () => _selection = _selection.copyWith(applyAlbum: v)),
              l10n: l10n,
            ),
            _buildFieldCheckbox(
              label: l10n.tagYear,
              value: _selection.applyYear,
              hasData: candidate.year?.isNotEmpty == true,
              onChanged: (v) => setState(
                  () => _selection = _selection.copyWith(applyYear: v)),
              l10n: l10n,
            ),
            _buildFieldCheckbox(
              label: l10n.tagTrack,
              value: _selection.applyTrackNumber,
              hasData: candidate.trackNumber?.isNotEmpty == true,
              onChanged: (v) => setState(
                  () => _selection = _selection.copyWith(applyTrackNumber: v)),
              l10n: l10n,
            ),
            _buildFieldCheckbox(
              label: l10n.tagCover,
              value: _selection.applyCover,
              hasData: candidate.hasCover,
              isEligible: candidate.coverPermission.isEligible,
              tooltip: candidate.coverPermission.isEligible
                  ? null
                  : (candidate.coverPermission.ineligibilityReason ??
                      l10n.coverIneligibleTooltip),
              onChanged: (v) => setState(
                  () => _selection = _selection.copyWith(applyCover: v)),
              l10n: l10n,
            ),
            _buildFieldCheckbox(
              label: l10n.tagLyrics,
              value: _selection.applyLyrics,
              hasData: candidate.hasLyrics,
              isEligible: candidate.lyricsPermission.isEligible,
              tooltip: candidate.lyricsPermission.isEligible
                  ? null
                  : (candidate.lyricsPermission.ineligibilityReason ??
                      l10n.lyricsIneligibleTooltip),
              onChanged: (v) => setState(
                  () => _selection = _selection.copyWith(applyLyrics: v)),
              l10n: l10n,
            ),
          ],
        ),
        const SizedBox(height: TeigiSpacing.md),

        // 3. Lyrics Preview Section (if lyrics exist)
        if (candidate.hasLyrics) ...[
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: TeigiSpacing.sm,
            runSpacing: 4,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.lyrics_rounded, size: 16, color: scheme.primary),
                  const SizedBox(width: 4),
                  Text(
                    l10n.previewLyrics,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                  ),
                ],
              ),
              _buildPermissionBadge(
                provenance: candidate.lyricsPermission,
                scheme: scheme,
                l10n: l10n,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Container(
            height: 120,
            width: double.infinity,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: scheme.borderSubtle),
            ),
            child: SingleChildScrollView(
              child: SelectableText(
                candidate.lyrics!,
                style: const TextStyle(fontSize: 11, height: 1.4),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildFieldCheckbox({
    required String label,
    required bool value,
    required bool hasData,
    bool isEligible = true,
    String? tooltip,
    required ValueChanged<bool> onChanged,
    required L10n l10n,
  }) {
    final canSelect = hasData && isEligible;
    String displayLabel = label;
    if (!hasData) {
      displayLabel = '$label (${l10n.unspecified})';
    } else if (!isEligible) {
      displayLabel = '$label (${l10n.permissionIneligible})';
    }

    final chip = FilterChip(
      label: Text(
        displayLabel,
        style: TextStyle(
          fontSize: 11,
          color: canSelect ? null : Colors.grey,
        ),
      ),
      selected: value && canSelect,
      onSelected: canSelect ? (val) => onChanged(val) : null,
    );

    if (tooltip != null && tooltip.isNotEmpty) {
      return Tooltip(
        message: tooltip,
        child: chip,
      );
    }
    return chip;
  }

  Widget _buildFooter(ColorScheme scheme, L10n l10n) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: TeigiSpacing.md,
        vertical: TeigiSpacing.sm,
      ),
      child: Row(
        children: [
          if (widget.allTracks.length > 1) ...[
            Expanded(
              child: CheckboxListTile(
                value: _applyToAll,
                onChanged: (val) => setState(() => _applyToAll = val ?? false),
                title: Text(
                  _applyToAll
                      ? l10n.applyToAllTracks(widget.allTracks.length)
                      : l10n.applyToCurrentOnly,
                  style: const TextStyle(fontSize: 12),
                ),
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
              ),
            ),
          ] else ...[
            const Spacer(),
          ],
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.cancel),
          ),
          const SizedBox(width: TeigiSpacing.sm),
          FilledButton.icon(
            onPressed:
                _candidates.isNotEmpty ? () => _applySelectedMatch() : null,
            icon: const Icon(Icons.check_rounded, size: 18),
            label: Text(l10n.applyMatch),
          ),
        ],
      ),
    );
  }
}
